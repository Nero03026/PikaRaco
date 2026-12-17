import AppKit
import Foundation
import Observation
import PikaRacoCore
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case dashboard = "總覽", systemJunk = "系統與快取清理", developerJunk = "開發者清理"
    case loginItems = "登入項目與背景活動", uninstaller = "刪除軟體與卸載", defaultApps = "預設開啟軟體"
    case spaceLens = "空間透鏡與大檔案", duplicates = "重複檔案掃描", systemMonitor = "效能最佳化與監控"
    var id: String { rawValue }
    var sfSymbol: String {
        switch self {
        case .dashboard: "sparkles.rectangle.stack"; case .systemJunk: "trash.slash"; case .developerJunk: "hammer.fill"
        case .loginItems: "bolt.badge.clock.fill"; case .uninstaller: "square.stack.3d.up.slash"; case .defaultApps: "app.badge.checkmark.fill"
        case .spaceLens: "chart.pie.fill"; case .duplicates: "doc.on.doc.fill"; case .systemMonitor: "gauge.with.dots.needle.67percent"
        }
    }
}

enum ScanKey: Hashable { case smart, sysJunk, devJunk, bg, btmReset, spaceLens, largeFiles, apps, defaultApps, assocUpdate, duplicates, purge }
struct PendingCleanTarget: Identifiable { let id = UUID(); let name: String; let url: URL; let size: Int64; let categoryLabel: String }
struct PendingCleanRequest: Identifiable {
    let id = UUID(); let title: String; let targets: [PendingCleanTarget]; var allowAdminFallback = false; var appsToQuitBeforeClean: [String] = []
    let onCompleted: @MainActor (CleanBatchResult) -> Void
    var totalSize: Int64 { targets.reduce(0) { saturatingAdd($0, $1.size) } }
    var mayRequireAdmin: Bool { allowAdminFallback && targets.contains { let p = $0.url.standardizedFileURL.path; return p.hasPrefix("/Library/Launch") || p.hasPrefix("/Library/PrivilegedHelperTools/") || p.hasPrefix("/Applications/") } }
}

@MainActor @Observable
final class AppState {
    var selectedSection: SidebarSection = .dashboard
    var themeMode: AppThemeMode = .light { didSet { applyAppearance() } }
    var hasFullDiskAccess = false; var metrics: SystemMetrics = .empty; var cpuHistory: [Double] = []; var trashSizeBytes: Int64 = 0
    var topMemoryProcesses: [ProcessUsageItem] = []; var topCPUProcesses: [ProcessUsageItem] = []
    var togglingServiceID: UUID?; var highLoadWarning: String?; var bannerMessage: String?; var bannerIsError = false
    var busy: Set<ScanKey> = []; var done: Set<ScanKey> = []
    var systemJunkItems: [CleanItem] = []; var developerJunkItems: [CleanItem] = []
    var backgroundItems: [BackgroundLoginItem] = []; var staleBTMItems: [StaleBTMItem] = []
    var spaceLensRootURL = FileManager.default.homeDirectoryForCurrentUser; var spaceLensHistory: [URL] = []; var spaceLensNodes: [SpaceNode] = []
    var largeFilesRootURL = FileManager.default.homeDirectoryForCurrentUser; var largeFileMinSizeMB = 50; var largeFileMinAgeDays = 0; var largeFiles: [LargeFileItem] = []
    var installedApps: [InstalledApp] = []; var selectedAppID: UUID?
    var fileAssociations: [FileAssociationItem] = []; var customExtensions: [String] = []
    var duplicateTargetFolders: [URL] = ["Downloads", "Desktop"].map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0) }
    var duplicateMinSizeKB = 1024; var duplicateGroups: [DuplicateGroup] = []; var duplicateProgress: DuplicateScanProgress?
    var isCleaning = false; var pendingCleanRequest: PendingCleanRequest?; var operationHistory: [CleanOperationEntry] = []

    @ObservationIgnored private var latestStatsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]
    @ObservationIgnored private var sustainedHighCPUTicks: [Int32: Int] = [:]
    private let safeOps = SafeFileOperations(); private let junkScanner = JunkScanner(); private let bgScanner = BackgroundItemsScanner()
    private let largeScanner = LargeFilesScanner(); private let uninstaller = AppUninstallerService(); private let defaultApps = DefaultAppsService()
    private let dupScanner = DuplicateScanner(); private let monitor = SystemMonitorService(); private let optimizer = ProcessOptimizerService(); private let permissions = PermissionService()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    init() { applyAppearance(); refreshPermissions(); startMonitoring() }
    func isBusy(_ k: ScanKey) -> Bool { busy.contains(k) }
    func isDone(_ k: ScanKey) -> Bool { done.contains(k) }
    func applyAppearance() { guard let app = NSApp else { return }; let t: NSAppearance? = themeMode == .light ? NSAppearance(named: .aqua) : (themeMode == .dark ? NSAppearance(named: .darkAqua) : nil); if app.appearance?.name != t?.name { app.appearance = t } }

    var systemJunkSelectedSize: Int64 { systemJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.reduce(0) { saturatingAdd($0, $1.size) } }
    var systemJunkTotalReclaimable: Int64 { systemJunkItems.filter { !$0.isReadOnlyHint }.reduce(0) { saturatingAdd($0, $1.size) } }
    var developerJunkSelectedSize: Int64 { developerJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.reduce(0) { saturatingAdd($0, $1.size) } }
    var developerJunkTotalReclaimable: Int64 { developerJunkItems.filter { !$0.isReadOnlyHint }.reduce(0) { saturatingAdd($0, $1.size) } }
    var notInstalledBackgroundCount: Int { backgroundItems.filter { $0.recommendation == .safeToRemove }.count + staleBTMItems.count }
    var selectedBackgroundItems: [BackgroundLoginItem] { backgroundItems.filter(\.isSelected) }
    var batchSelectedApps: [InstalledApp] { installedApps.filter(\.isSelectedForBatchUninstall) }
    var batchSelectedAppsSize: Int64 { batchSelectedApps.reduce(0) { saturatingAdd($0, $1.totalSize) } }
    var totalSessionReclaimedBytes: Int64 { operationHistory.filter(\.succeeded).reduce(0) { saturatingAdd($0, $1.reclaimedBytes) } }
    var duplicateSelectedSize: Int64 { duplicateGroups.reduce(0) { saturatingAdd($0, $1.selectedSize) } }
    var largeFilesSelectedSize: Int64 { largeFiles.filter(\.isSelected).reduce(0) { saturatingAdd($0, $1.size) } }

    func refreshPermissions() { hasFullDiskAccess = permissions.hasFullDiskAccess() }
    func openFullDiskAccessSettings() { NSWorkspace.shared.open(permissions.fullDiskAccessSettingsURL) }
    func openLoginItemsSettings() { NSWorkspace.shared.open(permissions.loginItemsSettingsURL) }

    func startMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            var tick = 0
            while let self, !Task.isCancelled {
                let s = await self.monitor.sampleMetrics(); self.metrics = s; self.cpuHistory.append(s.cpuUsagePercent)
                if self.cpuHistory.count > 30 { self.cpuHistory.removeFirst(self.cpuHistory.count - 30) }
                if tick % 2 == 0 { await self.refreshProcesses() }
                if tick % 5 == 0 { self.trashSizeBytes = await DiskScanner.itemSize(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) }
                tick += 1; try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refreshProcesses() async {
        let map = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, RunningAppMetadata(pid: $0.processIdentifier, localizedName: $0.localizedName, bundleIdentifier: $0.bundleIdentifier, bundlePath: $0.bundleURL?.path)) })
        let snap = await optimizer.sampleProcesses(runningApps: map, limit: 12)
        topMemoryProcesses = snap.topMemory; topCPUProcesses = snap.topCPU; latestStatsByPID = snap.statsByPID
        var active: Set<Int32> = [], offender: ProcessUsageItem?
        for p in topCPUProcesses where !p.isProtectedSystemProcess && p.cpuPercent >= 90 { active.insert(p.pid); sustainedHighCPUTicks[p.pid, default: 0] += 1; if sustainedHighCPUTicks[p.pid, default: 0] >= 3 && offender == nil { offender = p } }
        sustainedHighCPUTicks = sustainedHighCPUTicks.filter { active.contains($0.key) }
        highLoadWarning = metrics.memoryPressure == .critical ? "記憶體壓力緊繃（已用 \(Int(metrics.memoryUsageRatio * 100))%）" : offender.map { "高 CPU 警示：\($0.name)（\(String(format: "%.0f%%", $0.cpuPercent))）" }
    }

    func terminateProcess(_ p: ProcessUsageItem, force: Bool = false) async {
        guard !p.isProtectedSystemProcess else { showBanner("基於系統安全保護，禁止結束核心程序「\(p.name)」", isError: true); return }
        if let app = NSRunningApplication(processIdentifier: p.pid), (force ? app.forceTerminate() : app.terminate()) { showBanner("已\(force ? "強制結束" : "安全關閉")「\(p.name)」並釋放約 \(ByteFormat.string(from: p.memoryBytes)) 記憶體", isError: false) }
        else { let r = optimizer.terminateCLIProcess(pid: p.pid, name: p.name, bundleIdentifier: p.bundleIdentifier, force: force); showBanner(r.message, isError: !r.succeeded); guard r.succeeded else { return } }
        try? await Task.sleep(for: .milliseconds(600)); await refreshProcesses(); metrics = await monitor.sampleMetrics()
    }

    func purgeMemoryCache() async {
        await run(.purge) {
            let before = metrics.freeMemoryBytes, res = await optimizer.purgeDiskCache(); metrics = await monitor.sampleMetrics()
            let gain = metrics.freeMemoryBytes > before ? Int64(metrics.freeMemoryBytes - before) : 0
            showBanner(res.succeeded ? "\(res.message)\(gain > 10 * 1024 * 1024 ? "，可用記憶體增加約 \(ByteFormat.string(from: gain))" : "")" : res.message, isError: !res.succeeded)
        }
    }

    func toggleBackgroundService(_ item: BackgroundLoginItem) async {
        guard togglingServiceID == nil else { return }; togglingServiceID = item.id; defer { togglingServiceID = nil }
        let res = await optimizer.setBackgroundServiceRunning(item, shouldRun: !item.isRunning); showBanner(res.message, isError: !res.succeeded)
        try? await Task.sleep(for: .milliseconds(450)); await refreshProcesses(); await scanBackgroundItems()
    }

    private func run(_ key: ScanKey, markDone: Bool = false, _ work: () async -> Void) async {
        guard !busy.contains(key) else { return }; busy.insert(key); defer { busy.remove(key); if markDone { done.insert(key) } }; await work()
    }

    func runSmartScan() async {
        await run(.smart) {
            async let s: Void = scanSystemJunk(); async let d: Void = scanDeveloperJunk(); async let b: Void = scanBackgroundItems(); async let a: Void = scanInstalledApps(); _ = await (s, d, b, a)
            showBanner("智慧掃描完成：發現 \(ByteFormat.string(from: saturatingAdd(systemJunkTotalReclaimable, developerJunkTotalReclaimable))) 可清理快取\(notInstalledBackgroundCount > 0 ? "，以及 \(notInstalledBackgroundCount) 個建議清理的背景項目" : "")", isError: false)
        }
    }
    func scanSystemJunk() async { await run(.sysJunk, markDone: true) { systemJunkItems = await junkScanner.scanSystemJunk() } }
    func scanDeveloperJunk() async { await run(.devJunk, markDone: true) { developerJunkItems = await junkScanner.scanDeveloperJunk() } }
    func scanBackgroundItems() async {
        await run(.bg, markDone: true) {
            if latestStatsByPID.isEmpty { await refreshProcesses() }
            let st = latestStatsByPID; async let i = bgScanner.scan(statsByPID: st); async let g = bgScanner.scanStaleBTMItems(); (backgroundItems, staleBTMItems) = await (i, g)
        }
    }
    func resetMacOSBTMDatabase() async { await run(.btmReset) { let r = await safeOps.resetMacOSBTMDatabase(); showBanner(r.message, isError: !r.succeeded); if r.succeeded { await scanBackgroundItems() } } }
    func scanSpaceLens(at url: URL? = nil, pushHistory: Bool = false) async {
        if let t = url { if pushHistory && t != spaceLensRootURL { spaceLensHistory.append(spaceLensRootURL) }; spaceLensRootURL = t }
        await run(.spaceLens) { spaceLensNodes = await largeScanner.scanDirectoryNodes(at: spaceLensRootURL) }
    }
    func spaceLensGoBack() async { if let prev = spaceLensHistory.popLast() { await scanSpaceLens(at: prev) } }
    func scanLargeFiles() async { await run(.largeFiles, markDone: true) { largeFiles = await largeScanner.scanLargeAndOldFiles(in: largeFilesRootURL, minSizeBytes: Int64(largeFileMinSizeMB) * 1024 * 1024, minAgeDays: largeFileMinAgeDays) } }
    func scanInstalledApps() async {
        await run(.apps, markDone: true) {
            installedApps = await uninstaller.scanInstalledApps(runningBundleIDs: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)))
            if selectedAppID == nil || !installedApps.contains(where: { $0.id == selectedAppID }) { selectedAppID = installedApps.first?.id }
        }
    }
    func quitRunningApp(bundleIdentifier: String?) {
        guard let bid = bundleIdentifier, !bid.isEmpty else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: bid).forEach { $0.terminate() }
        Task { try? await Task.sleep(for: .milliseconds(800)); let r = !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty; for i in installedApps.indices where installedApps[i].bundleIdentifier == bid { installedApps[i].isRunning = r } }
    }
    func scanDuplicates() async {
        await run(.duplicates, markDone: true) {
            duplicateProgress = DuplicateScanProgress(stage: "正在準備掃描...", processedFiles: 0, candidateGroups: 0); defer { duplicateProgress = nil }
            duplicateGroups = await dupScanner.scan(in: duplicateTargetFolders, minFileSize: Int64(duplicateMinSizeKB) * 1024) { [weak self] p in Task { @MainActor in self?.duplicateProgress = p } }
        }
    }
    func scanDefaultApps() async { await run(.defaultApps, markDone: true) { fileAssociations = await defaultApps.scanAssociations(customExtensions: customExtensions) } }
    func addCustomExtension(_ raw: String) async {
        guard let n = DefaultAppsService.normalizeExtension(raw) else { showBanner("請輸入有效的副檔名（例如 md、mp4、toml，不含斜線或特殊字元）", isError: true); return }
        if !customExtensions.contains(n) && !DefaultAppsService.presets.contains(where: { $0.ext == n }) { customExtensions.insert(n, at: 0) }
        await scanDefaultApps(); let ok = fileAssociations.contains { $0.fileExtension == n }
        showBanner(ok ? "已加入並讀取 .\(n) 檔案的預設開啟軟體" : "找不到副檔名 .\(n) 對應的系統檔案類型", isError: !ok)
    }
    func pickFileAndInspectExtension() async {
        guard let u = openPanel(title: "選擇任一檔案以查詢並修改其預設開啟軟體", files: true, dirs: false) else { return }
        if u.pathExtension.isEmpty { showBanner("所選檔案「\(u.lastPathComponent)」沒有副檔名，無法依副檔名指定預設軟體", isError: true) } else { await addCustomExtension(u.pathExtension) }
    }
    func pickApplicationBundle(title: String = "選擇要設為預設的應用程式 (.app)") -> URL? { openPanel(title: title, files: true, dirs: false, dir: URL(fileURLWithPath: "/Applications"), types: [.application]) }
    func setDefaultApp(_ appURL: URL, for item: FileAssociationItem) async {
        await run(.assocUpdate) {
            let r = await defaultApps.setDefaultApplication(appURL, forExtension: item.fileExtension); showBanner(r.message, isError: !r.succeeded)
            if r.succeeded, let u = defaultApps.inspectExtension(item.fileExtension, description: item.displayDescription, group: item.group), let i = fileAssociations.firstIndex(where: { $0.id == item.id }) { fileAssociations[i] = u }
        }
    }
    func batchSetDefaultApp(_ appURL: URL, for group: FileTypeGroup) async {
        let targets = fileAssociations.filter { $0.group == group }.map(\.fileExtension); guard !targets.isEmpty else { return }
        await run(.assocUpdate) { let r = await defaultApps.batchSetDefaultApplication(appURL, forExtensions: targets); showBanner(r.message, isError: r.succeeded == 0); await scanDefaultApps() }
    }

    private func presentClean(_ title: String, targets: [PendingCleanTarget], allowAdmin: Bool = false, quit: [String] = [], onDone: @escaping @MainActor (Set<String>) -> Void) {
        guard !targets.isEmpty else { return }
        pendingCleanRequest = PendingCleanRequest(title: title, targets: targets, allowAdminFallback: allowAdmin, appsToQuitBeforeClean: quit) { onDone(Set($0.entries.filter(\.succeeded).map { $0.originalURL.standardizedFileURL.path })) }
    }
    private func cleaned(_ done: Set<String>, _ url: URL) -> Bool { done.contains(url.standardizedFileURL.path) }
    func requestCleanJunk(isDev: Bool) {
        let src = isDev ? developerJunkItems : systemJunkItems
        presentClean(isDev ? "確認將開發者快取移至垃圾桶" : "確認將系統快取與垃圾移至垃圾桶", targets: src.filter { $0.isSelected && !$0.isReadOnlyHint }.map { PendingCleanTarget(name: $0.name, url: $0.url, size: $0.size, categoryLabel: $0.category.rawValue) }) { [weak self] d in
            guard let self else { return }; if isDev { developerJunkItems.removeAll { cleaned(d, $0.url) } } else { systemJunkItems.removeAll { cleaned(d, $0.url) } }
        }
    }
    func requestRemoveBackgroundItems() {
        let t = selectedBackgroundItems.map { PendingCleanTarget(name: $0.label, url: $0.plistURL, size: max(1, $0.fileSize), categoryLabel: "\($0.scope.shortLabel) · \($0.status.rawValue)") }
        presentClean("確認卸載並移除 \(t.count) 個背景登入項目", targets: t, allowAdmin: true) { [weak self] d in self?.backgroundItems.removeAll { self?.cleaned(d, $0.plistURL) ?? false } }
    }
    func requestCleanSpaceNode(_ n: SpaceNode) { presentClean("確認將所選項目移至垃圾桶", targets: [PendingCleanTarget(name: n.name, url: n.url, size: n.size, categoryLabel: n.isDirectory ? "資料夾" : "檔案")]) { [weak self] d in self?.spaceLensNodes.removeAll { self?.cleaned(d, $0.url) ?? false } } }
    func requestCleanLargeFiles() { presentClean("確認將所選大檔案移至垃圾桶", targets: largeFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.name, url: $0.url, size: $0.size, categoryLabel: "大檔案 / 舊檔案") }) { [weak self] d in self?.largeFiles.removeAll { self?.cleaned(d, $0.url) ?? false } } }
    func requestUninstallApp(_ app: InstalledApp) {
        let t = (app.includeAppBundle ? [PendingCleanTarget(name: "\(app.name).app", url: app.appURL, size: app.appSize, categoryLabel: "應用程式本體")] : []) + app.relatedFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: $0.kind) }
        presentClean("確認刪除軟體「\(app.name)」並移至垃圾桶", targets: t, allowAdmin: true, quit: (app.isRunning && app.includeAppBundle) ? [app.bundleIdentifier].compactMap { $0 } : []) { [weak self] d in
            guard let self, let i = installedApps.firstIndex(where: { $0.id == app.id }) else { return }
            if cleaned(d, app.appURL) { installedApps.remove(at: i); selectedAppID = installedApps.first?.id } else { installedApps[i].relatedFiles.removeAll { cleaned(d, $0.url) } }
        }
    }
    func requestBatchUninstallApps() {
        let sel = batchSelectedApps, t = sel.flatMap { a in [PendingCleanTarget(name: "\(a.name).app", url: a.appURL, size: a.appSize, categoryLabel: "應用程式本體")] + a.relatedFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: "\(a.name) · \($0.kind)") } }
        presentClean("確認批次刪除 \(sel.count) 個軟體並移至垃圾桶", targets: t, allowAdmin: true, quit: sel.filter(\.isRunning).compactMap(\.bundleIdentifier)) { [weak self] d in
            guard let self else { return }; installedApps.removeAll { cleaned(d, $0.appURL) }
            for i in installedApps.indices { installedApps[i].relatedFiles.removeAll { cleaned(d, $0.url) }; installedApps[i].isSelectedForBatchUninstall = false }
            if !installedApps.contains(where: { $0.id == selectedAppID }) { selectedAppID = installedApps.first?.id }
        }
    }
    func requestCleanDuplicates() {
        let t = duplicateGroups.flatMap { $0.files.filter(\.isSelectedForTrash) }.map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: "重複檔案") }
        presentClean("確認將重複檔案移至垃圾桶", targets: t) { [weak self] d in
            guard let self else { return }
            for i in duplicateGroups.indices { duplicateGroups[i].files.removeAll { cleaned(d, $0.url) }; duplicateGroups[i].enforceKeepOneInvariant() }
            duplicateGroups.removeAll { $0.files.count < 2 }
        }
    }
    func executePendingClean() async {
        guard let req = pendingCleanRequest, !isCleaning else { return }; isCleaning = true; defer { isCleaning = false; pendingCleanRequest = nil }
        if !req.appsToQuitBeforeClean.isEmpty { req.appsToQuitBeforeClean.forEach { NSRunningApplication.runningApplications(withBundleIdentifier: $0).forEach { $0.terminate() } }; try? await Task.sleep(for: .milliseconds(900)) }
        let res = await safeOps.moveItemsToTrash(req.targets.map { ($0.url, $0.size) }, allowAdminFallback: req.allowAdminFallback)
        operationHistory.insert(contentsOf: res.entries.reversed(), at: 0); req.onCompleted(res)
        trashSizeBytes = await DiskScanner.itemSize(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")); metrics = await monitor.sampleMetrics()
        if res.failureCount == 0 { showBanner("已安全移至垃圾桶：共 \(res.successCount) 個項目（\(ByteFormat.string(from: res.totalReclaimedBytes))），隨時可於垃圾桶還原", isError: false) }
        else if res.successCount > 0 { showBanner("已移至垃圾桶 \(res.successCount) 項（\(ByteFormat.string(from: res.totalReclaimedBytes))），另有 \(res.failureCount) 項因權限或取消授權略過", isError: true) }
        else { showBanner("無法移至垃圾桶：\(res.entries.first?.errorMessage ?? "權限不足或已取消授權")", isError: true) }
    }

    func setFlag<T: Identifiable>(_ list: ReferenceWritableKeyPath<AppState, [T]>, id: T.ID, _ key: WritableKeyPath<T, Bool>, _ val: Bool) { if let i = self[keyPath: list].firstIndex(where: { $0.id == id }) { self[keyPath: list][i][keyPath: key] = val } }
    func setAppRelatedFileSelected(appID: UUID, fileID: UUID, isSelected: Bool) { if let ai = installedApps.firstIndex(where: { $0.id == appID }), let fi = installedApps[ai].relatedFiles.firstIndex(where: { $0.id == fileID }) { installedApps[ai].relatedFiles[fi].isSelected = isSelected } }
    func setDuplicateFileSelected(groupID: UUID, fileID: UUID, isSelected: Bool) { guard let gi = duplicateGroups.firstIndex(where: { $0.id == groupID }) else { return }; if !duplicateGroups[gi].setSelected(fileID: fileID, isSelected: isSelected) { showBanner("安全提示：每組重複檔案至少會保留 1 份原始檔案", isError: true) } }
    func revealInFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func openTrashInFinder() { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) }
    func pickFolder(title: String) -> URL? { openPanel(title: title, files: false, dirs: true) }
    private func openPanel(title: String, files: Bool, dirs: Bool, dir: URL? = nil, types: [UTType]? = nil) -> URL? {
        let p = NSOpenPanel(); p.title = title; p.canChooseFiles = files; p.canChooseDirectories = dirs; if let dir { p.directoryURL = dir }; if let types { p.allowedContentTypes = types }; return p.runModal() == .OK ? p.url : nil
    }
    func showBanner(_ text: String, isError: Bool) { bannerMessage = text; bannerIsError = isError }
    func dismissBanner() { bannerMessage = nil }
}
