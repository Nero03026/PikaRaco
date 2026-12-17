import Foundation

public enum ByteFormat {
    private static let units: [(UInt8, UInt8)] = [(0x42, 0), (0x4B, 0x42), (0x4D, 0x42), (0x47, 0x42), (0x54, 0x42), (0x50, 0x42), (0x45, 0x42)]
    @inline(__always) public static func string(from bytes: Int64) -> String { bytes > 0 ? string(from: UInt64(bytes)) : "0 B" }
    public static func string(from v: UInt64) -> String {
        if v == 0 { return "0 B" }
        if v < 1_000 { return String(unsafeUninitializedCapacity: 6) { b in let p = writeDigits(Int(v), into: b); b[p] = 0x20; b[p + 1] = 0x42; return p + 2 } }
        var idx = 1, div: UInt64 = 1_000
        while idx < 6 && v >= div &* 1_000 { div &*= 1_000; idx += 1 }
        let q = v / div; var mode: UInt8; var scaled: Int
        if q < 10 { let d = div / 100, s = Int(v / d + ((v % d) >= d / 2 ? 1 : 0)); (mode, scaled) = s >= 1000 ? (1, 100) : (2, s) }
        else if q < 100 { let d = div / 10, s = Int(v / d + ((v % d) >= d / 2 ? 1 : 0)); (mode, scaled) = s >= 1000 ? (0, 100) : (1, s) }
        else { let s = Int(q + ((v % div) >= div / 2 ? 1 : 0)); if s >= 1000 && idx < 6 { idx += 1; (mode, scaled) = (2, 100) } else { (mode, scaled) = (0, s) } }
        let u = units[idx]
        return String(unsafeUninitializedCapacity: 10) { b in
            var p = 0
            if mode == 2 { b[0] = 0x30 &+ UInt8(scaled / 100); b[1] = 0x2E; b[2] = 0x30 &+ UInt8((scaled / 10) % 10); b[3] = 0x30 &+ UInt8(scaled % 10); p = 4 }
            else if mode == 1 { p = writeDigits(scaled / 10, into: b); b[p] = 0x2E; b[p + 1] = 0x30 &+ UInt8(scaled % 10); p += 2 }
            else { p = writeDigits(scaled, into: b) }
            b[p] = 0x20; b[p + 1] = u.0; b[p + 2] = u.1; return p + 3
        }
    }
    @inline(__always) private static func writeDigits(_ n: Int, into b: UnsafeMutableBufferPointer<UInt8>) -> Int {
        var p = 0; if n >= 100 { b[p] = 0x30 &+ UInt8(n / 100); p += 1 }; if n >= 10 { b[p] = 0x30 &+ UInt8((n / 10) % 10); p += 1 }; b[p] = 0x30 &+ UInt8(n % 10); return p + 1
    }
}

@inline(__always) public func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 { let r = a.addingReportingOverflow(max(0, b)); return r.overflow ? .max : r.partialValue }
@inline(__always) public func saturatingMul(_ a: Int64, _ b: Int64) -> Int64 { guard a > 0 && b > 0 else { return 0 }; let r = a.multipliedReportingOverflow(by: b); return r.overflow ? .max : r.partialValue }

public enum CleanSafetyLevel: String, Sendable, CaseIterable, Codable { case safe = "安全", moderate = "建議確認", caution = "謹慎清理" }
public enum JunkCategory: String, Sendable, CaseIterable, Identifiable, Codable {
    case userCaches = "使用者快取", appLogs = "應用程式日誌", browserCaches = "瀏覽器快取", savedState = "應用程式暫存狀態", crashReports = "當機與診斷報告", trash = "垃圾桶項目", mailAttachments = "郵件下載附件"
    case xcodeDerivedData = "Xcode 編譯快取", xcodeArchives = "Xcode 封存與裝置支援", simulatorCaches = "模擬器快取", homebrew = "Homebrew 下載快取", nodeJS = "Node.js / npm / pnpm / Yarn", python = "Python / pip / uv 快取", rustAndGo = "Rust / Go / Gradle 快取", cocoaPodsAndSPM = "CocoaPods / SwiftPM 快取", dockerInfo = "Docker 磁碟映像（僅檢視）"
    public var id: String { rawValue }
    public var isDeveloperCategory: Bool { switch self { case .userCaches, .appLogs, .browserCaches, .savedState, .crashReports, .trash, .mailAttachments: false; default: true } }
    public var sfSymbol: String { switch self { case .userCaches: "archivebox"; case .appLogs: "doc.text"; case .browserCaches: "globe"; case .savedState: "clock.arrow.circlepath"; case .crashReports: "exclamationmark.triangle"; case .trash: "trash"; case .mailAttachments: "paperclip"; case .xcodeDerivedData: "hammer"; case .xcodeArchives: "shippingbox"; case .simulatorCaches: "iphone"; case .homebrew: "mug"; case .nodeJS: "cube.transparent"; case .python: "chevron.left.forwardslash.chevron.right"; case .rustAndGo: "gearshape.2"; case .cocoaPodsAndSPM: "swift"; case .dockerInfo: "shippingbox.circle" } }
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name, detail: String; public let url: URL; public let size: Int64; public let category: JunkCategory; public let safety: CleanSafetyLevel; public let isReadOnlyHint: Bool; public var isSelected: Bool
    public init(id: UUID = UUID(), name: String, url: URL, size: Int64, category: JunkCategory, safety: CleanSafetyLevel = .safe, detail: String = "", isReadOnlyHint: Bool = false, isSelected: Bool = true) {
        self.id = id; self.name = name; self.url = url; self.size = max(0, size); self.category = category; self.safety = safety; self.detail = detail; self.isReadOnlyHint = isReadOnlyHint; self.isSelected = isReadOnlyHint ? false : isSelected
    }
}
public struct AppRelatedFile: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let size: Int64; public let kind: String; public var isSelected: Bool
    public init(id: UUID = UUID(), url: URL, size: Int64, kind: String, isSelected: Bool = true) { self.id = id; self.url = url; self.size = max(0, size); self.kind = kind; self.isSelected = isSelected }
}
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let bundleIdentifier, version: String?; public let appURL: URL; public let appSize: Int64; public var relatedFiles: [AppRelatedFile]; public var includeAppBundle, isRunning, isSelectedForBatchUninstall: Bool
    public init(id: UUID = UUID(), name: String, bundleIdentifier: String?, version: String?, appURL: URL, appSize: Int64, relatedFiles: [AppRelatedFile] = [], includeAppBundle: Bool = true, isRunning: Bool = false, isSelectedForBatchUninstall: Bool = false) {
        self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier; self.version = version; self.appURL = appURL; self.appSize = max(0, appSize); self.relatedFiles = relatedFiles; self.includeAppBundle = includeAppBundle; self.isRunning = isRunning; self.isSelectedForBatchUninstall = isSelectedForBatchUninstall
    }
    public var relatedSize: Int64 { relatedFiles.reduce(0) { saturatingAdd($0, $1.size) } }
    public var totalSize: Int64 { saturatingAdd(appSize, relatedSize) }
    public var selectedURLs: [URL] { (includeAppBundle ? [appURL] : []) + relatedFiles.filter(\.isSelected).map(\.url) }
    public var selectedSize: Int64 { relatedFiles.filter(\.isSelected).reduce(includeAppBundle ? appSize : 0) { saturatingAdd($0, $1.size) } }
}
public struct DuplicateFileEntry: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let size: Int64; public let modifiedDate: Date; public var isSelectedForTrash: Bool
    public init(id: UUID = UUID(), url: URL, size: Int64, modifiedDate: Date, isSelectedForTrash: Bool = false) { self.id = id; self.url = url; self.size = max(0, size); self.modifiedDate = modifiedDate; self.isSelectedForTrash = isSelectedForTrash }
}
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: UUID; public let sha256: String; public let fileSize: Int64; public var files: [DuplicateFileEntry]
    public init(id: UUID = UUID(), sha256: String, fileSize: Int64, files: [DuplicateFileEntry]) { self.id = id; self.sha256 = sha256; self.fileSize = max(0, fileSize); self.files = files; enforceKeepOneInvariant() }
    public var reclaimableSize: Int64 { saturatingMul(Int64(max(0, files.count - 1)), fileSize) }
    public var selectedSize: Int64 { files.filter(\.isSelectedForTrash).reduce(0) { saturatingAdd($0, $1.size) } }
    public mutating func enforceKeepOneInvariant() { if !files.isEmpty && files.allSatisfy(\.isSelectedForTrash) { files[0].isSelectedForTrash = false } }
    @discardableResult public mutating func setSelected(fileID: UUID, isSelected: Bool) -> Bool {
        guard let i = files.firstIndex(where: { $0.id == fileID }) else { return false }
        if isSelected && !files[i].isSelectedForTrash && files.filter(\.isSelectedForTrash).count >= files.count - 1 { return false }
        files[i].isSelectedForTrash = isSelected; return true
    }
    public mutating func applySmartSelection(keepNewest: Bool) {
        files.sort { $0.modifiedDate != $1.modifiedDate ? (keepNewest ? $0.modifiedDate > $1.modifiedDate : $0.modifiedDate < $1.modifiedDate) : $0.url.standardizedFileURL.path < $1.url.standardizedFileURL.path }
        for i in files.indices { files[i].isSelectedForTrash = i > 0 }
    }
}
public struct LargeFileItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let name, fileExtension: String; public let size: Int64; public let modifiedDate: Date; public let lastAccessedDate: Date?; public var isSelected: Bool
    public init(id: UUID = UUID(), url: URL, name: String, size: Int64, modifiedDate: Date, lastAccessedDate: Date? = nil, fileExtension: String, isSelected: Bool = false) { self.id = id; self.url = url; self.name = name; self.size = max(0, size); self.modifiedDate = modifiedDate; self.lastAccessedDate = lastAccessedDate; self.fileExtension = fileExtension; self.isSelected = isSelected }
    public var ageInDays: Int { max(0, Int(Date().timeIntervalSince(lastAccessedDate.map { max($0, modifiedDate) } ?? modifiedDate) / 86_400)) }
}
public struct SpaceNode: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let url: URL; public let size: Int64; public let isDirectory: Bool; public let itemCount: Int
    public init(id: UUID = UUID(), name: String, url: URL, size: Int64, isDirectory: Bool, itemCount: Int = 1) { self.id = id; self.name = name; self.url = url; self.size = max(0, size); self.isDirectory = isDirectory; self.itemCount = max(0, itemCount) }
}
public enum BackgroundItemScope: String, Sendable, CaseIterable, Codable {
    case userLaunchAgent = "使用者背景代理 (~/Library/LaunchAgents)", globalLaunchAgent = "系統全域代理 (/Library/LaunchAgents)", globalLaunchDaemon = "系統常駐服務 (/Library/LaunchDaemons)", privilegedHelper = "特權輔助工具 (/Library/PrivilegedHelperTools)"
    public var shortLabel: String { switch self { case .userLaunchAgent: "使用者代理"; case .globalLaunchAgent: "全域代理"; case .globalLaunchDaemon: "系統服務"; case .privilegedHelper: "輔助工具" } }
    public var requiresAdmin: Bool { self != .userLaunchAgent }
}
public enum BackgroundItemStatus: String, Sendable, CaseIterable, Codable {
    case orphanedAppRemoved = "軟體已移除（孤立殘留）", orphanedMissingExecutable = "執行檔遺失（孤立殘留）", unmatchedBackground = "非目前安裝的軟體", homebrewService = "Homebrew 開發服務", installedApp = "已安裝軟體"
    public var isNotInstalledApp: Bool { self != .installedApp }; public var isConfirmedOrphan: Bool { self == .orphanedAppRemoved || self == .orphanedMissingExecutable }
}
public enum RemovalRecommendation: String, Sendable, CaseIterable, Codable { case safeToRemove = "可以安全移除", removableIfUnused = "沒在用可移除", keepRecommended = "建議保留" }
public enum StaleBTMReason: String, Sendable, Codable { case appDeleted = "軟體已刪除（macOS 資料庫幽靈快取）", appInTrash = "軟體仍在垃圾桶中（尚未清空）" }
public struct StaleBTMItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name, urlPath, itemType: String; public let bundleIdentifier: String?; public let reason: StaleBTMReason
    public init(id: UUID = UUID(), name: String, bundleIdentifier: String?, urlPath: String, itemType: String, reason: StaleBTMReason) { self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier; self.urlPath = urlPath; self.itemType = itemType; self.reason = reason }
}
public struct BackgroundLoginItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let label, friendlyName, explanation, impactNote: String; public let systemSettingsName, executablePath, matchedAppName: String?; public let plistURL: URL; public let executableExists, isRunning, runAtLoad: Bool; public let associatedBundleIDs: [String]; public let scope: BackgroundItemScope; public let status: BackgroundItemStatus; public let recommendation: RemovalRecommendation; public let pid: Int?; public let memoryBytes, fileSize: Int64; public let cpuPercent: Double; public var isSelected: Bool
    public init(id: UUID = UUID(), label: String, friendlyName: String? = nil, systemSettingsName: String? = nil, plistURL: URL, executablePath: String?, executableExists: Bool, associatedBundleIDs: [String] = [], scope: BackgroundItemScope, status: BackgroundItemStatus, recommendation: RemovalRecommendation = .removableIfUnused, explanation: String = "", impactNote: String = "", matchedAppName: String? = nil, isRunning: Bool = false, pid: Int? = nil, memoryBytes: Int64 = 0, cpuPercent: Double = 0, runAtLoad: Bool = false, fileSize: Int64 = 0, isSelected: Bool = false) {
        self.id = id; self.label = label; self.friendlyName = friendlyName ?? label; self.systemSettingsName = systemSettingsName; self.plistURL = plistURL; self.executablePath = executablePath; self.executableExists = executableExists; self.associatedBundleIDs = associatedBundleIDs; self.scope = scope; self.status = status; self.recommendation = recommendation; self.explanation = explanation; self.impactNote = impactNote; self.matchedAppName = matchedAppName; self.isRunning = isRunning; self.pid = pid; self.memoryBytes = max(0, memoryBytes); self.cpuPercent = cpuPercent.isFinite ? max(0, cpuPercent) : 0; self.runAtLoad = runAtLoad; self.fileSize = max(0, fileSize); self.isSelected = isSelected
    }
}
public enum MemoryPressureLevel: String, Sendable, Equatable, Codable { case normal = "正常", warning = "偏高", critical = "緊繃" }
public struct RunningAppMetadata: Sendable, Hashable {
    public let pid: Int32; public let localizedName, bundleIdentifier, bundlePath: String?
    public init(pid: Int32, localizedName: String?, bundleIdentifier: String?, bundlePath: String?) { self.pid = pid; self.localizedName = localizedName; self.bundleIdentifier = bundleIdentifier; self.bundlePath = bundlePath }
}
public struct ProcessUsageItem: Identifiable, Hashable, Sendable {
    public let id, pid: Int32; public let name, commandName: String; public let bundleIdentifier, appPath: String?; public let cpuPercent: Double; public let memoryBytes: Int64; public let isProtectedSystemProcess: Bool
    public init(pid: Int32, name: String, commandName: String, bundleIdentifier: String? = nil, appPath: String? = nil, cpuPercent: Double, memoryBytes: Int64, isProtectedSystemProcess: Bool) { self.id = pid; self.pid = pid; self.name = name; self.commandName = commandName; self.bundleIdentifier = bundleIdentifier; self.appPath = appPath; self.cpuPercent = cpuPercent.isFinite ? max(0, cpuPercent) : 0; self.memoryBytes = max(0, memoryBytes); self.isProtectedSystemProcess = isProtectedSystemProcess }
    public var isHighCPU: Bool { cpuPercent >= 80.0 }
}
public struct SystemMetrics: Sendable, Equatable {
    public let timestamp: Date; public let cpuUsagePercent, cpuUserPercent, cpuSystemPercent: Double; public let totalMemoryBytes, usedMemoryBytes, activeMemoryBytes, wiredMemoryBytes, compressedMemoryBytes, freeMemoryBytes, swapUsedBytes, swapTotalBytes: UInt64; public let memoryPressure: MemoryPressureLevel; public let totalDiskBytes, availableDiskBytes, usedDiskBytes, purgeableDiskBytes: Int64; public let uptimeSeconds: TimeInterval
    public init(timestamp: Date = Date(), cpuUsagePercent: Double = 0, cpuUserPercent: Double = 0, cpuSystemPercent: Double = 0, totalMemoryBytes: UInt64 = 0, usedMemoryBytes: UInt64 = 0, activeMemoryBytes: UInt64 = 0, wiredMemoryBytes: UInt64 = 0, compressedMemoryBytes: UInt64 = 0, freeMemoryBytes: UInt64 = 0, swapUsedBytes: UInt64 = 0, swapTotalBytes: UInt64 = 0, memoryPressure: MemoryPressureLevel = .normal, totalDiskBytes: Int64 = 0, availableDiskBytes: Int64 = 0, usedDiskBytes: Int64 = 0, purgeableDiskBytes: Int64 = 0, uptimeSeconds: TimeInterval = 0) {
        self.timestamp = timestamp; self.cpuUsagePercent = cpuUsagePercent; self.cpuUserPercent = cpuUserPercent; self.cpuSystemPercent = cpuSystemPercent; self.totalMemoryBytes = totalMemoryBytes; self.usedMemoryBytes = usedMemoryBytes; self.activeMemoryBytes = activeMemoryBytes; self.wiredMemoryBytes = wiredMemoryBytes; self.compressedMemoryBytes = compressedMemoryBytes; self.freeMemoryBytes = freeMemoryBytes; self.swapUsedBytes = swapUsedBytes; self.swapTotalBytes = swapTotalBytes; self.memoryPressure = memoryPressure; self.totalDiskBytes = totalDiskBytes; self.availableDiskBytes = availableDiskBytes; self.usedDiskBytes = usedDiskBytes; self.purgeableDiskBytes = purgeableDiskBytes; self.uptimeSeconds = uptimeSeconds
    }
    public var memoryUsageRatio: Double { totalMemoryBytes > 0 ? min(1, max(0, Double(usedMemoryBytes) / Double(totalMemoryBytes))) : 0 }
    public var diskUsageRatio: Double { totalDiskBytes > 0 ? min(1, max(0, Double(usedDiskBytes) / Double(totalDiskBytes))) : 0 }
    public static let empty = SystemMetrics()
}
public struct CleanOperationEntry: Identifiable, Sendable {
    public let id: UUID; public let timestamp: Date; public let originalURL: URL; public let trashedURL: URL?; public let reclaimedBytes: Int64; public let succeeded: Bool; public let errorMessage: String?
    public init(id: UUID = UUID(), timestamp: Date = Date(), originalURL: URL, trashedURL: URL?, reclaimedBytes: Int64, succeeded: Bool, errorMessage: String? = nil) { self.id = id; self.timestamp = timestamp; self.originalURL = originalURL; self.trashedURL = trashedURL; self.reclaimedBytes = max(0, reclaimedBytes); self.succeeded = succeeded; self.errorMessage = errorMessage }
}
public struct CleanBatchResult: Sendable {
    public let entries: [CleanOperationEntry]; public let totalReclaimedBytes: Int64; public let successCount, failureCount: Int
    public init(entries: [CleanOperationEntry]) { self.entries = entries; var total: Int64 = 0, ok = 0; for e in entries where e.succeeded { ok += 1; total = saturatingAdd(total, e.reclaimedBytes) }; self.totalReclaimedBytes = total; self.successCount = ok; self.failureCount = entries.count - ok }
}
public enum FileTypeGroup: String, Sendable, CaseIterable, Identifiable, Codable {
    case code = "程式碼與文字", documents = "文件與電子書", video = "影片媒體", audio = "音訊媒體", images = "圖片與設計", archives = "壓縮檔", custom = "自訂副檔名"
    public var id: String { rawValue }
    public var sfSymbol: String { switch self { case .code: "chevron.left.forwardslash.chevron.right"; case .documents: "doc.richtext"; case .video: "film"; case .audio: "music.note"; case .images: "photo"; case .archives: "archivebox"; case .custom: "sparkle.magnifyingglass" } }
}
public struct FileAssociationItem: Identifiable, Hashable, Sendable {
    public let id, fileExtension, utTypeIdentifier, displayDescription: String; public let group: FileTypeGroup; public var defaultAppURL: URL?; public var defaultAppName: String?; public var candidateAppURLs: [URL]
    public init(fileExtension: String, utTypeIdentifier: String, displayDescription: String, group: FileTypeGroup, defaultAppURL: URL?, defaultAppName: String?, candidateAppURLs: [URL]) { let low = fileExtension.lowercased(); self.id = low; self.fileExtension = low; self.utTypeIdentifier = utTypeIdentifier; self.displayDescription = displayDescription; self.group = group; self.defaultAppURL = defaultAppURL; self.defaultAppName = defaultAppName; self.candidateAppURLs = candidateAppURLs }
}
