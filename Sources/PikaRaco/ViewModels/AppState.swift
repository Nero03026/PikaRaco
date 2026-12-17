import AppKit
import Foundation
import Observation
import PikaRacoCore
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case dashboard = "總覽"
    case systemJunk = "系統與快取清理"
    case developerJunk = "開發者清理"
    case loginItems = "登入項目與背景活動"
    case uninstaller = "刪除軟體與卸載"
    case defaultApps = "預設開啟軟體"
    case spaceLens = "空間透鏡與大檔案"
    case duplicates = "重複檔案掃描"
    case systemMonitor = "效能最佳化與監控"

    var id: String { rawValue }
    var sfSymbol: String {
        switch self {
        case .dashboard: "sparkles.rectangle.stack"
        case .systemJunk: "trash.slash"
        case .developerJunk: "hammer.fill"
        case .loginItems: "bolt.badge.clock.fill"
        case .uninstaller: "square.stack.3d.up.slash"
        case .defaultApps: "app.badge.checkmark.fill"
        case .spaceLens: "chart.pie.fill"
        case .duplicates: "doc.on.doc.fill"
        case .systemMonitor: "gauge.with.dots.needle.67percent"
        }
    }
}

struct PendingCleanTarget: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
    let size: Int64
    let categoryLabel: String
}

struct PendingCleanRequest: Identifiable {
    let id = UUID()
    let title: String
    let targets: [PendingCleanTarget]
    var allowAdminFallback = false
    var appsToQuitBeforeClean: [String] = []
    let onCompleted: @MainActor (CleanBatchResult) -> Void

    var totalSize: Int64 { targets.reduce(0) { $0 + $1.size } }
    var mayRequireAdmin: Bool {
        allowAdminFallback && targets.contains {
            let p = $0.url.standardizedFileURL.path
            return p.hasPrefix("/Library/Launch") || p.hasPrefix("/Library/PrivilegedHelperTools/") || p.hasPrefix("/Applications/")
        }
    }
}

@MainActor
@Observable
final class AppState {
    // Navigation & Theme
    var selectedSection: SidebarSection = .dashboard
    var themeMode: AppThemeMode = .light { didSet { applyAppearance() } }

    // Permissions, Telemetry & Optimizer
    var hasFullDiskAccess = false
    var metrics: SystemMetrics = .empty
    var cpuHistory: [Double] = []
    var trashSizeBytes: Int64 = 0
    var topMemoryProcesses: [ProcessUsageItem] = []
    var topCPUProcesses: [ProcessUsageItem] = []
    var isPurgingCache = false
    var togglingServiceID: UUID?
    var highLoadWarning: String?
    private var latestStatsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]
    private var sustainedHighCPUTicks: [Int32: Int] = [:]

    // Module Data & Scan Flags
    var systemJunkItems: [CleanItem] = []; var isScanningSystemJunk = false; var hasScannedSystemJunk = false
    var developerJunkItems: [CleanItem] = []; var isScanningDeveloperJunk = false; var hasScannedDeveloperJunk = false
    var backgroundItems: [BackgroundLoginItem] = []; var staleBTMItems: [StaleBTMItem] = []
    var isScanningBackgroundItems = false; var isResettingBTM = false; var hasScannedBackgroundItems = false

    var spaceLensRootURL = FileManager.default.homeDirectoryForCurrentUser
    var spaceLensHistory: [URL] = []; var spaceLensNodes: [SpaceNode] = []; var isScanningSpaceLens = false

    var largeFilesRootURL = FileManager.default.homeDirectoryForCurrentUser
    var largeFileMinSizeMB = 50; var largeFileMinAgeDays = 0
    var largeFiles: [LargeFileItem] = []; var isScanningLargeFiles = false; var hasScannedLargeFiles = false

    var installedApps: [InstalledApp] = []; var selectedAppID: UUID?
    var isScanningApps = false; var hasScannedApps = false

    var fileAssociations: [FileAssociationItem] = []; var customExtensions: [String] = []
    var isScanningAssociations = false; var hasScannedAssociations = false; var isUpdatingAssociation = false

    var duplicateTargetFolders: [URL] = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    ]
    var duplicateMinSizeKB = 1024; var duplicateGroups: [DuplicateGroup] = []
    var duplicateProgress: DuplicateScanProgress?; var isScanningDuplicates = false; var hasScannedDuplicates = false

    // Shared Action State
    var isRunningSmartScan = false; var isCleaning = false
    var pendingCleanRequest: PendingCleanRequest?
    var operationHistory: [CleanOperationEntry] = []
    var bannerMessage: String?; var bannerIsError = false

    // Services
    private let safeOps = SafeFileOperations()
    private let junkScanner = JunkScanner()
    private let backgroundItemsScanner = BackgroundItemsScanner()
    private let largeFilesScanner = LargeFilesScanner()
    private let appUninstaller = AppUninstallerService()
    private let defaultAppsService = DefaultAppsService()
    private let duplicateScanner = DuplicateScanner()
    private let monitorService = SystemMonitorService()
    private let processOptimizer = ProcessOptimizerService()
    private let permissionService = PermissionService()
    private var monitorTask: Task<Void, Never>?

    init() { applyAppearance(); refreshPermissions(); startMonitoring() }

    func applyAppearance() {
        guard let app = NSApp else { return }
        let target: NSAppearance? = switch themeMode {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
        if app.appearance?.name != target?.name { app.appearance = target }
    }

    // MARK: - Derived Totals

    var systemJunkSelectedSize: Int64 { systemJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.reduce(0) { $0 + $1.size } }
    var systemJunkTotalReclaimable: Int64 { systemJunkItems.filter { !$0.isReadOnlyHint }.reduce(0) { $0 + $1.size } }
    var developerJunkSelectedSize: Int64 { developerJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.reduce(0) { $0 + $1.size } }
    var developerJunkTotalReclaimable: Int64 { developerJunkItems.filter { !$0.isReadOnlyHint }.reduce(0) { $0 + $1.size } }
    var notInstalledBackgroundCount: Int { backgroundItems.filter { $0.recommendation == .safeToRemove }.count + staleBTMItems.count }
    var selectedBackgroundItems: [BackgroundLoginItem] { backgroundItems.filter(\.isSelected) }
    var batchSelectedApps: [InstalledApp] { installedApps.filter(\.isSelectedForBatchUninstall) }
    var batchSelectedAppsSize: Int64 { batchSelectedApps.reduce(0) { $0 + $1.totalSize } }
    var totalSessionReclaimedBytes: Int64 { operationHistory.filter(\.succeeded).reduce(0) { $0 + $1.reclaimedBytes } }
    var duplicateSelectedSize: Int64 { duplicateGroups.reduce(0) { $0 + $1.selectedSize } }
    var largeFilesSelectedSize: Int64 { largeFiles.filter(\.isSelected).reduce(0) { $0 + $1.size } }

    // MARK: - Monitoring & Performance Optimization

    func refreshPermissions() { hasFullDiskAccess = permissionService.hasFullDiskAccess() }
    func openFullDiskAccessSettings() { NSWorkspace.shared.open(permissionService.fullDiskAccessSettingsURL) }
    func openLoginItemsSettings() { NSWorkspace.shared.open(permissionService.loginItemsSettingsURL) }

    func startMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            guard let self else { return }
            var tick = 0
            while !Task.isCancelled {
                let sample = await self.monitorService.sampleMetrics()
                self.metrics = sample
                self.cpuHistory.append(sample.cpuUsagePercent)
                if self.cpuHistory.count > 30 { self.cpuHistory.removeFirst(self.cpuHistory.count - 30) }
                if tick % 2 == 0 { await self.refreshProcesses() }
                if tick % 5 == 0 {
                    let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
                    self.trashSizeBytes = await DiskScanner.itemSize(at: trash)
                }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refreshProcesses() async {
        let runningMap = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map {
            ($0.processIdentifier, RunningAppMetadata(pid: $0.processIdentifier, localizedName: $0.localizedName,
                                                      bundleIdentifier: $0.bundleIdentifier, bundlePath: $0.bundleURL?.path))
        })
        let snapshot = await processOptimizer.sampleProcesses(runningApps: runningMap, limit: 12)
        topMemoryProcesses = snapshot.topMemory
        topCPUProcesses = snapshot.topCPU
        latestStatsByPID = snapshot.statsByPID
        evaluateHighLoadAlert()
    }

    private func evaluateHighLoadAlert() {
        var activeHigh: Set<Int32> = [], offender: ProcessUsageItem?
        for proc in topCPUProcesses where !proc.isProtectedSystemProcess && proc.cpuPercent >= 90 {
            activeHigh.insert(proc.pid)
            sustainedHighCPUTicks[proc.pid, default: 0] += 1
            if sustainedHighCPUTicks[proc.pid, default: 0] >= 3 && offender == nil { offender = proc }
        }
        sustainedHighCPUTicks = sustainedHighCPUTicks.filter { activeHigh.contains($0.key) }
        if metrics.memoryPressure == .critical { highLoadWarning = "記憶體壓力緊繃（已用 \(Int(metrics.memoryUsageRatio * 100))%）" }
        else if let o = offender { highLoadWarning = "高 CPU 警示：\(o.name)（\(String(format: "%.0f%%", o.cpuPercent))）" }
        else { highLoadWarning = nil }
    }

    func terminateProcess(_ proc: ProcessUsageItem, force: Bool = false) async {
        guard !proc.isProtectedSystemProcess else { showBanner("基於系統安全保護，禁止結束核心程序「\(proc.name)」", isError: true); return }
        if let app = NSRunningApplication(processIdentifier: proc.pid), (force ? app.forceTerminate() : app.terminate()) {
            showBanner("已\(force ? "強制結束" : "安全關閉")「\(proc.name)」並釋放約 \(ByteFormat.string(from: proc.memoryBytes)) 記憶體", isError: false)
        } else {
            let res = processOptimizer.terminateCLIProcess(pid: proc.pid, name: proc.name, bundleIdentifier: proc.bundleIdentifier, force: force)
            showBanner(res.message, isError: !res.succeeded)
            guard res.succeeded else { return }
        }
        try? await Task.sleep(for: .milliseconds(600))
        await refreshProcesses()
        metrics = await monitorService.sampleMetrics()
    }

    func purgeMemoryCache() async {
        guard !isPurgingCache else { return }
        isPurgingCache = true; defer { isPurgingCache = false }
        let before = metrics.freeMemoryBytes
        let res = await processOptimizer.purgeDiskCache()
        metrics = await monitorService.sampleMetrics()
        if res.succeeded {
            let gain = metrics.freeMemoryBytes > before ? Int64(metrics.freeMemoryBytes - before) : 0
            showBanner("\(res.message)\(gain > 10 * 1024 * 1024 ? "，可用記憶體增加約 \(ByteFormat.string(from: gain))" : "")", isError: false)
        } else { showBanner(res.message, isError: true) }
    }

    func toggleBackgroundService(_ item: BackgroundLoginItem) async {
        guard togglingServiceID == nil else { return }
        togglingServiceID = item.id; defer { togglingServiceID = nil }
        let res = await processOptimizer.setBackgroundServiceRunning(item, shouldRun: !item.isRunning)
        showBanner(res.message, isError: !res.succeeded)
        try? await Task.sleep(for: .milliseconds(450))
        await refreshProcesses(); await scanBackgroundItems()
    }

    // MARK: - Scans

    func runSmartScan() async {
        guard !isRunningSmartScan else { return }
        isRunningSmartScan = true; defer { isRunningSmartScan = false }
        async let s: Void = scanSystemJunk()
        async let d: Void = scanDeveloperJunk()
        async let b: Void = scanBackgroundItems()
        async let a: Void = scanInstalledApps()
        _ = await (s, d, b, a)
        let total = systemJunkTotalReclaimable + developerJunkTotalReclaimable
        let bg = notInstalledBackgroundCount > 0 ? "，以及 \(notInstalledBackgroundCount) 個建議清理的背景項目" : ""
        showBanner("智慧掃描完成：發現 \(ByteFormat.string(from: total)) 可清理快取\(bg)", isError: false)
    }

    func scanSystemJunk() async {
        guard !isScanningSystemJunk else { return }
        isScanningSystemJunk = true; defer { isScanningSystemJunk = false; hasScannedSystemJunk = true }
        systemJunkItems = await junkScanner.scanSystemJunk()
    }

    func scanDeveloperJunk() async {
        guard !isScanningDeveloperJunk else { return }
        isScanningDeveloperJunk = true; defer { isScanningDeveloperJunk = false; hasScannedDeveloperJunk = true }
        developerJunkItems = await junkScanner.scanDeveloperJunk()
    }

    func scanBackgroundItems() async {
        guard !isScanningBackgroundItems else { return }
        isScanningBackgroundItems = true; defer { isScanningBackgroundItems = false; hasScannedBackgroundItems = true }
        if latestStatsByPID.isEmpty { await refreshProcesses() }
        let stats = latestStatsByPID
        async let items = backgroundItemsScanner.scan(statsByPID: stats)
        async let stale = backgroundItemsScanner.scanStaleBTMItems()
        (backgroundItems, staleBTMItems) = await (items, stale)
    }

    func resetMacOSBTMDatabase() async {
        guard !isResettingBTM else { return }
        isResettingBTM = true; defer { isResettingBTM = false }
        let res = await safeOps.resetMacOSBTMDatabase()
        showBanner(res.message, isError: !res.succeeded)
        if res.succeeded { await scanBackgroundItems() }
    }

    func scanSpaceLens(at url: URL? = nil, pushHistory: Bool = false) async {
        if let target = url {
            if pushHistory && target != spaceLensRootURL { spaceLensHistory.append(spaceLensRootURL) }
            spaceLensRootURL = target
        }
        isScanningSpaceLens = true; defer { isScanningSpaceLens = false }
        spaceLensNodes = await largeFilesScanner.scanDirectoryNodes(at: spaceLensRootURL)
    }

    func spaceLensGoBack() async {
        guard let prev = spaceLensHistory.popLast() else { return }
        await scanSpaceLens(at: prev, pushHistory: false)
    }

    func scanLargeFiles() async {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true; defer { isScanningLargeFiles = false; hasScannedLargeFiles = true }
        largeFiles = await largeFilesScanner.scanLargeAndOldFiles(
            in: largeFilesRootURL, minSizeBytes: Int64(largeFileMinSizeMB) * 1024 * 1024, minAgeDays: largeFileMinAgeDays
        )
    }

    func scanInstalledApps() async {
        guard !isScanningApps else { return }
        isScanningApps = true; defer { isScanningApps = false; hasScannedApps = true }
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        installedApps = await appUninstaller.scanInstalledApps(runningBundleIDs: runningIDs)
        if selectedAppID == nil || !installedApps.contains(where: { $0.id == selectedAppID }) {
            selectedAppID = installedApps.first?.id
        }
    }

    func quitRunningApp(bundleIdentifier: String?) {
        guard let bid = bundleIdentifier, !bid.isEmpty else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: bid).forEach { $0.terminate() }
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
            for i in installedApps.indices where installedApps[i].bundleIdentifier == bid { installedApps[i].isRunning = running }
        }
    }

    func scanDuplicates() async {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        duplicateProgress = DuplicateScanProgress(stage: "正在準備掃描...", processedFiles: 0, candidateGroups: 0)
        defer { isScanningDuplicates = false; hasScannedDuplicates = true; duplicateProgress = nil }
        duplicateGroups = await duplicateScanner.scan(in: duplicateTargetFolders, minFileSize: Int64(duplicateMinSizeKB) * 1024) { [weak self] p in
            Task { @MainActor in self?.duplicateProgress = p }
        }
    }

    // MARK: - Default Opening Apps Management

    func scanDefaultApps() async {
        guard !isScanningAssociations else { return }
        isScanningAssociations = true; defer { isScanningAssociations = false; hasScannedAssociations = true }
        fileAssociations = await defaultAppsService.scanAssociations(customExtensions: customExtensions)
    }

    func addCustomExtension(_ raw: String) async {
        guard let norm = DefaultAppsService.normalizeExtension(raw) else {
            showBanner("請輸入有效的副檔名（例如 md、mp4、toml，不含斜線或特殊字元）", isError: true)
            return
        }
        if !customExtensions.contains(norm) && !DefaultAppsService.presets.contains(where: { $0.ext == norm }) {
            customExtensions.insert(norm, at: 0)
        }
        await scanDefaultApps()
        if fileAssociations.contains(where: { $0.fileExtension == norm }) {
            showBanner("已加入並讀取 .\(norm) 檔案的預設開啟軟體", isError: false)
        } else {
            showBanner("找不到副檔名 .\(norm) 對應的系統檔案類型", isError: true)
        }
    }

    func pickFileAndInspectExtension() async {
        let panel = NSOpenPanel()
        panel.title = "選擇任一檔案以查詢並修改其預設開啟軟體"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = url.pathExtension
        guard !ext.isEmpty else {
            showBanner("所選檔案「\(url.lastPathComponent)」沒有副檔名，無法依副檔名指定預設軟體", isError: true)
            return
        }
        await addCustomExtension(ext)
    }

    func pickApplicationBundle(title: String = "選擇要設為預設的應用程式 (.app)") -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func setDefaultApp(_ appURL: URL, for item: FileAssociationItem) async {
        guard !isUpdatingAssociation else { return }
        isUpdatingAssociation = true; defer { isUpdatingAssociation = false }
        let res = await defaultAppsService.setDefaultApplication(appURL, forExtension: item.fileExtension)
        showBanner(res.message, isError: !res.succeeded)
        if res.succeeded, let updated = defaultAppsService.inspectExtension(item.fileExtension, description: item.displayDescription, group: item.group),
           let idx = fileAssociations.firstIndex(where: { $0.id == item.id }) {
            fileAssociations[idx] = updated
        }
    }

    func batchSetDefaultApp(_ appURL: URL, for group: FileTypeGroup) async {
        guard !isUpdatingAssociation else { return }
        let targets = fileAssociations.filter { $0.group == group }.map(\.fileExtension)
        guard !targets.isEmpty else { return }
        isUpdatingAssociation = true; defer { isUpdatingAssociation = false }
        let res = await defaultAppsService.batchSetDefaultApplication(appURL, forExtensions: targets)
        showBanner(res.message, isError: res.succeeded == 0)
        await scanDefaultApps()
    }

    // MARK: - Unified Safe Cleanup Preview & Execution

    private func presentClean(_ title: String, targets: [PendingCleanTarget], allowAdmin: Bool = false, quit: [String] = [], onDone: @escaping @MainActor (Set<String>) -> Void) {
        guard !targets.isEmpty else { return }
        pendingCleanRequest = PendingCleanRequest(title: title, targets: targets, allowAdminFallback: allowAdmin, appsToQuitBeforeClean: quit) { res in
            onDone(Set(res.entries.filter(\.succeeded).map { $0.originalURL.standardizedFileURL.path }))
        }
    }

    func requestCleanSystemJunk() {
        let t = systemJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.map { PendingCleanTarget(name: $0.name, url: $0.url, size: $0.size, categoryLabel: $0.category.rawValue) }
        presentClean("確認將系統快取與垃圾移至垃圾桶", targets: t) { [weak self] done in self?.systemJunkItems.removeAll { done.contains($0.url.standardizedFileURL.path) } }
    }

    func requestCleanDeveloperJunk() {
        let t = developerJunkItems.filter { $0.isSelected && !$0.isReadOnlyHint }.map { PendingCleanTarget(name: $0.name, url: $0.url, size: $0.size, categoryLabel: $0.category.rawValue) }
        presentClean("確認將開發者快取移至垃圾桶", targets: t) { [weak self] done in self?.developerJunkItems.removeAll { done.contains($0.url.standardizedFileURL.path) } }
    }

    func requestRemoveBackgroundItems() {
        let t = selectedBackgroundItems.map { PendingCleanTarget(name: $0.label, url: $0.plistURL, size: max(1, $0.fileSize), categoryLabel: "\($0.scope.shortLabel) · \($0.status.rawValue)") }
        presentClean("確認卸載並移除 \(t.count) 個背景登入項目", targets: t, allowAdmin: true) { [weak self] done in self?.backgroundItems.removeAll { done.contains($0.plistURL.standardizedFileURL.path) } }
    }

    func requestCleanSpaceNode(_ node: SpaceNode) {
        presentClean("確認將所選項目移至垃圾桶", targets: [PendingCleanTarget(name: node.name, url: node.url, size: node.size, categoryLabel: node.isDirectory ? "資料夾" : "檔案")]) { [weak self] done in
            self?.spaceLensNodes.removeAll { done.contains($0.url.standardizedFileURL.path) }
        }
    }

    func requestCleanLargeFiles() {
        let t = largeFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.name, url: $0.url, size: $0.size, categoryLabel: "大檔案 / 舊檔案") }
        presentClean("確認將所選大檔案移至垃圾桶", targets: t) { [weak self] done in self?.largeFiles.removeAll { done.contains($0.url.standardizedFileURL.path) } }
    }

    func requestUninstallApp(_ app: InstalledApp) {
        let t = (app.includeAppBundle ? [PendingCleanTarget(name: "\(app.name).app", url: app.appURL, size: app.appSize, categoryLabel: "應用程式本體")] : [])
            + app.relatedFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: $0.kind) }
        let quit = (app.isRunning && app.includeAppBundle) ? [app.bundleIdentifier].compactMap { $0 } : []
        presentClean("確認刪除軟體「\(app.name)」並移至垃圾桶", targets: t, allowAdmin: true, quit: quit) { [weak self] done in
            guard let self, let i = self.installedApps.firstIndex(where: { $0.id == app.id }) else { return }
            if done.contains(app.appURL.standardizedFileURL.path) { self.installedApps.remove(at: i); self.selectedAppID = self.installedApps.first?.id }
            else { self.installedApps[i].relatedFiles.removeAll { done.contains($0.url.standardizedFileURL.path) } }
        }
    }

    func requestBatchUninstallApps() {
        let sel = batchSelectedApps
        let t = sel.flatMap { app in
            [PendingCleanTarget(name: "\(app.name).app", url: app.appURL, size: app.appSize, categoryLabel: "應用程式本體")]
            + app.relatedFiles.filter(\.isSelected).map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: "\(app.name) · \($0.kind)") }
        }
        presentClean("確認批次刪除 \(sel.count) 個軟體並移至垃圾桶", targets: t, allowAdmin: true, quit: sel.filter(\.isRunning).compactMap(\.bundleIdentifier)) { [weak self] done in
            guard let self else { return }
            self.installedApps.removeAll { done.contains($0.appURL.standardizedFileURL.path) }
            for i in self.installedApps.indices {
                self.installedApps[i].relatedFiles.removeAll { done.contains($0.url.standardizedFileURL.path) }
                self.installedApps[i].isSelectedForBatchUninstall = false
            }
            if !self.installedApps.contains(where: { $0.id == self.selectedAppID }) { self.selectedAppID = self.installedApps.first?.id }
        }
    }

    func requestCleanDuplicates() {
        let t = duplicateGroups.flatMap { $0.files.filter(\.isSelectedForTrash) }.map { PendingCleanTarget(name: $0.url.lastPathComponent, url: $0.url, size: $0.size, categoryLabel: "重複檔案") }
        presentClean("確認將重複檔案移至垃圾桶", targets: t) { [weak self] done in
            guard let self else { return }
            for i in self.duplicateGroups.indices {
                self.duplicateGroups[i].files.removeAll { done.contains($0.url.standardizedFileURL.path) }
                self.duplicateGroups[i].enforceKeepOneInvariant()
            }
            self.duplicateGroups.removeAll { $0.files.count < 2 }
        }
    }

    func executePendingClean() async {
        guard let req = pendingCleanRequest, !isCleaning else { return }
        isCleaning = true; defer { isCleaning = false; pendingCleanRequest = nil }
        if !req.appsToQuitBeforeClean.isEmpty {
            req.appsToQuitBeforeClean.forEach { bid in NSRunningApplication.runningApplications(withBundleIdentifier: bid).forEach { $0.terminate() } }
            try? await Task.sleep(for: .milliseconds(900))
        }
        let result = await safeOps.moveItemsToTrash(req.targets.map { ($0.url, $0.size) }, allowAdminFallback: req.allowAdminFallback)
        operationHistory.insert(contentsOf: result.entries.reversed(), at: 0)
        req.onCompleted(result)
        trashSizeBytes = await DiskScanner.itemSize(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        metrics = await monitorService.sampleMetrics()

        if result.failureCount == 0 {
            showBanner("已安全移至垃圾桶：共 \(result.successCount) 個項目（\(ByteFormat.string(from: result.totalReclaimedBytes))），隨時可於垃圾桶還原", isError: false)
        } else if result.successCount > 0 {
            showBanner("已移至垃圾桶 \(result.successCount) 項（\(ByteFormat.string(from: result.totalReclaimedBytes))），另有 \(result.failureCount) 項因權限或取消授權略過", isError: true)
        } else {
            showBanner("無法移至垃圾桶：\(result.entries.first?.errorMessage ?? "權限不足或已取消授權")", isError: true)
        }
    }

    // MARK: - Safe ID-Based Selection Helpers (Bug #1 Guarantee)

    private func setFlag<T: Identifiable>(in list: inout [T], id: T.ID, _ keyPath: WritableKeyPath<T, Bool>, _ value: Bool) {
        if let i = list.firstIndex(where: { $0.id == id }) { list[i][keyPath: keyPath] = value }
    }

    func setSystemJunkSelected(id: UUID, isSelected: Bool) { setFlag(in: &systemJunkItems, id: id, \.isSelected, isSelected) }
    func setDeveloperJunkSelected(id: UUID, isSelected: Bool) { setFlag(in: &developerJunkItems, id: id, \.isSelected, isSelected) }
    func setBackgroundItemSelected(id: UUID, isSelected: Bool) { setFlag(in: &backgroundItems, id: id, \.isSelected, isSelected) }
    func setLargeFileSelected(id: UUID, isSelected: Bool) { setFlag(in: &largeFiles, id: id, \.isSelected, isSelected) }
    func setAppBatchSelected(appID: UUID, isSelected: Bool) { setFlag(in: &installedApps, id: appID, \.isSelectedForBatchUninstall, isSelected) }
    func setAppIncludeBundle(appID: UUID, include: Bool) { setFlag(in: &installedApps, id: appID, \.includeAppBundle, include) }
    func setAppRelatedFileSelected(appID: UUID, fileID: UUID, isSelected: Bool) {
        if let ai = installedApps.firstIndex(where: { $0.id == appID }) { setFlag(in: &installedApps[ai].relatedFiles, id: fileID, \.isSelected, isSelected) }
    }
    func setDuplicateFileSelected(groupID: UUID, fileID: UUID, isSelected: Bool) {
        guard let gi = duplicateGroups.firstIndex(where: { $0.id == groupID }) else { return }
        if !duplicateGroups[gi].setSelected(fileID: fileID, isSelected: isSelected) {
            showBanner("安全提示：每組重複檔案至少會保留 1 份原始檔案", isError: true)
        }
    }

    // MARK: - Helpers

    func revealInFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func openTrashInFinder() { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) }
    func pickFolder(title: String) -> URL? {
        let p = NSOpenPanel(); p.title = title; p.canChooseFiles = false; p.canChooseDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }
    func showBanner(_ text: String, isError: Bool) { bannerMessage = text; bannerIsError = isError }
    func dismissBanner() { bannerMessage = nil }
}
