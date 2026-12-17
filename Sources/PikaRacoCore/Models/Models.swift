import Foundation

// MARK: - Zero-Allocation Byte Formatter (O(1), Total over all Int64)

public enum ByteFormat {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
    public static func string(from bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        var v = Double(bytes), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return "\(bytes) B" }
        return String(format: v >= 100 ? "%.0f %@" : (v >= 10 ? "%.1f %@" : "%.2f %@"), v, units[i])
    }
}

public enum CleanSafetyLevel: String, Sendable, CaseIterable, Codable {
    case safe = "安全", moderate = "建議確認", caution = "謹慎清理"
}

public enum JunkCategory: String, Sendable, CaseIterable, Identifiable, Codable {
    case userCaches = "使用者快取", appLogs = "應用程式日誌", browserCaches = "瀏覽器快取"
    case savedState = "應用程式暫存狀態", crashReports = "當機與診斷報告", trash = "垃圾桶項目", mailAttachments = "郵件下載附件"
    case xcodeDerivedData = "Xcode 編譯快取", xcodeArchives = "Xcode 封存與裝置支援", simulatorCaches = "模擬器快取"
    case homebrew = "Homebrew 下載快取", nodeJS = "Node.js / npm / pnpm / Yarn", python = "Python / pip / uv 快取"
    case rustAndGo = "Rust / Go / Gradle 快取", cocoaPodsAndSPM = "CocoaPods / SwiftPM 快取", dockerInfo = "Docker 磁碟映像（僅檢視）"

    public var id: String { rawValue }
    public var isDeveloperCategory: Bool {
        switch self {
        case .xcodeDerivedData, .xcodeArchives, .simulatorCaches, .homebrew, .nodeJS, .python, .rustAndGo, .cocoaPodsAndSPM, .dockerInfo: true
        default: false
        }
    }
    public var sfSymbol: String {
        switch self {
        case .userCaches: "archivebox"; case .appLogs: "doc.text"; case .browserCaches: "globe"
        case .savedState: "clock.arrow.circlepath"; case .crashReports: "exclamationmark.triangle"
        case .trash: "trash"; case .mailAttachments: "paperclip"; case .xcodeDerivedData: "hammer"
        case .xcodeArchives: "shippingbox"; case .simulatorCaches: "iphone"; case .homebrew: "mug"
        case .nodeJS: "cube.transparent"; case .python: "chevron.left.forwardslash.chevron.right"
        case .rustAndGo: "gearshape.2"; case .cocoaPodsAndSPM: "swift"; case .dockerInfo: "shippingbox.circle"
        }
    }
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let url: URL; public let size: Int64
    public let category: JunkCategory; public let safety: CleanSafetyLevel; public let detail: String
    public let isReadOnlyHint: Bool; public var isSelected: Bool
    public init(id: UUID = UUID(), name: String, url: URL, size: Int64, category: JunkCategory,
                safety: CleanSafetyLevel = .safe, detail: String = "", isReadOnlyHint: Bool = false, isSelected: Bool = true) {
        self.id = id; self.name = name; self.url = url; self.size = size; self.category = category
        self.safety = safety; self.detail = detail; self.isReadOnlyHint = isReadOnlyHint
        self.isSelected = isReadOnlyHint ? false : isSelected
    }
}

public struct AppRelatedFile: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let size: Int64; public let kind: String; public var isSelected: Bool
    public init(id: UUID = UUID(), url: URL, size: Int64, kind: String, isSelected: Bool = true) {
        self.id = id; self.url = url; self.size = size; self.kind = kind; self.isSelected = isSelected
    }
}

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let bundleIdentifier, version: String?
    public let appURL: URL; public let appSize: Int64; public var relatedFiles: [AppRelatedFile]
    public var includeAppBundle, isRunning, isSelectedForBatchUninstall: Bool
    public init(id: UUID = UUID(), name: String, bundleIdentifier: String?, version: String?, appURL: URL, appSize: Int64,
                relatedFiles: [AppRelatedFile] = [], includeAppBundle: Bool = true, isRunning: Bool = false, isSelectedForBatchUninstall: Bool = false) {
        self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier; self.version = version
        self.appURL = appURL; self.appSize = appSize; self.relatedFiles = relatedFiles
        self.includeAppBundle = includeAppBundle; self.isRunning = isRunning; self.isSelectedForBatchUninstall = isSelectedForBatchUninstall
    }
    public var relatedSize: Int64 { relatedFiles.reduce(0) { $0 + $1.size } }
    public var totalSize: Int64 { appSize + relatedSize }
    public var selectedURLs: [URL] { (includeAppBundle ? [appURL] : []) + relatedFiles.filter(\.isSelected).map(\.url) }
    public var selectedSize: Int64 { (includeAppBundle ? appSize : 0) + relatedFiles.filter(\.isSelected).reduce(0) { $0 + $1.size } }
}

public struct DuplicateFileEntry: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let size: Int64; public let modifiedDate: Date; public var isSelectedForTrash: Bool
    public init(id: UUID = UUID(), url: URL, size: Int64, modifiedDate: Date, isSelectedForTrash: Bool = false) {
        self.id = id; self.url = url; self.size = size; self.modifiedDate = modifiedDate; self.isSelectedForTrash = isSelectedForTrash
    }
}

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: UUID; public let sha256: String; public let fileSize: Int64; public var files: [DuplicateFileEntry]
    public init(id: UUID = UUID(), sha256: String, fileSize: Int64, files: [DuplicateFileEntry]) {
        self.id = id; self.sha256 = sha256; self.fileSize = fileSize; self.files = files
        enforceKeepOneInvariant()
    }
    public var reclaimableSize: Int64 { Int64(max(0, files.count - 1)) * fileSize }
    public var selectedSize: Int64 { files.filter(\.isSelectedForTrash).reduce(0) { $0 + $1.size } }
    public mutating func enforceKeepOneInvariant() {
        if !files.isEmpty && files.allSatisfy(\.isSelectedForTrash) { files[0].isSelectedForTrash = false }
    }
    @discardableResult
    public mutating func setSelected(fileID: UUID, isSelected: Bool) -> Bool {
        guard let i = files.firstIndex(where: { $0.id == fileID }) else { return false }
        if isSelected && !files[i].isSelectedForTrash && files.filter(\.isSelectedForTrash).count >= files.count - 1 { return false }
        files[i].isSelectedForTrash = isSelected; return true
    }
    public mutating func applySmartSelection(keepNewest: Bool) {
        files.sort { keepNewest ? ($0.modifiedDate > $1.modifiedDate) : ($0.modifiedDate < $1.modifiedDate) }
        for i in files.indices { files[i].isSelectedForTrash = i > 0 }
    }
}

public struct LargeFileItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let url: URL; public let name: String; public let size: Int64
    public let modifiedDate: Date; public let lastAccessedDate: Date?; public let fileExtension: String; public var isSelected: Bool
    public init(id: UUID = UUID(), url: URL, name: String, size: Int64, modifiedDate: Date, lastAccessedDate: Date? = nil, fileExtension: String, isSelected: Bool = false) {
        self.id = id; self.url = url; self.name = name; self.size = size; self.modifiedDate = modifiedDate
        self.lastAccessedDate = lastAccessedDate; self.fileExtension = fileExtension; self.isSelected = isSelected
    }
    public var ageInDays: Int { max(0, Calendar.current.dateComponents([.day], from: lastAccessedDate ?? modifiedDate, to: Date()).day ?? 0) }
}

public struct SpaceNode: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let url: URL; public let size: Int64; public let isDirectory: Bool; public let itemCount: Int
    public init(id: UUID = UUID(), name: String, url: URL, size: Int64, isDirectory: Bool, itemCount: Int = 1) {
        self.id = id; self.name = name; self.url = url; self.size = size; self.isDirectory = isDirectory; self.itemCount = itemCount
    }
}

public enum BackgroundItemScope: String, Sendable, CaseIterable, Codable {
    case userLaunchAgent = "使用者背景代理 (~/Library/LaunchAgents)"
    case globalLaunchAgent = "系統全域代理 (/Library/LaunchAgents)"
    case globalLaunchDaemon = "系統常駐服務 (/Library/LaunchDaemons)"
    case privilegedHelper = "特權輔助工具 (/Library/PrivilegedHelperTools)"
    public var shortLabel: String {
        switch self { case .userLaunchAgent: "使用者代理"; case .globalLaunchAgent: "全域代理"; case .globalLaunchDaemon: "系統服務"; case .privilegedHelper: "輔助工具" }
    }
    public var requiresAdmin: Bool { self != .userLaunchAgent }
}

public enum BackgroundItemStatus: String, Sendable, CaseIterable, Codable {
    case orphanedAppRemoved = "軟體已移除（孤立殘留）", orphanedMissingExecutable = "執行檔遺失（孤立殘留）"
    case unmatchedBackground = "非目前安裝的軟體", homebrewService = "Homebrew 開發服務", installedApp = "已安裝軟體"
    public var isNotInstalledApp: Bool { self != .installedApp }
    public var isConfirmedOrphan: Bool { self == .orphanedAppRemoved || self == .orphanedMissingExecutable }
}

public enum RemovalRecommendation: String, Sendable, CaseIterable, Codable {
    case safeToRemove = "可以安全移除", removableIfUnused = "沒在用可移除", keepRecommended = "建議保留"
}

public enum StaleBTMReason: String, Sendable, Codable {
    case appDeleted = "軟體已刪除（macOS 資料庫幽靈快取）", appInTrash = "軟體仍在垃圾桶中（尚未清空）"
}

public struct StaleBTMItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let name: String; public let bundleIdentifier: String?
    public let urlPath, itemType: String; public let reason: StaleBTMReason
    public init(id: UUID = UUID(), name: String, bundleIdentifier: String?, urlPath: String, itemType: String, reason: StaleBTMReason) {
        self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier; self.urlPath = urlPath; self.itemType = itemType; self.reason = reason
    }
}

public struct BackgroundLoginItem: Identifiable, Hashable, Sendable {
    public let id: UUID; public let label, friendlyName: String; public let systemSettingsName: String?
    public let plistURL: URL; public let executablePath: String?; public let executableExists: Bool
    public let associatedBundleIDs: [String]; public let scope: BackgroundItemScope; public let status: BackgroundItemStatus
    public let recommendation: RemovalRecommendation; public let explanation, impactNote: String; public let matchedAppName: String?
    public let isRunning: Bool; public let pid: Int?; public let memoryBytes: Int64; public let cpuPercent: Double
    public let runAtLoad: Bool; public let fileSize: Int64; public var isSelected: Bool
    public init(id: UUID = UUID(), label: String, friendlyName: String? = nil, systemSettingsName: String? = nil,
                plistURL: URL, executablePath: String?, executableExists: Bool, associatedBundleIDs: [String] = [],
                scope: BackgroundItemScope, status: BackgroundItemStatus, recommendation: RemovalRecommendation = .removableIfUnused,
                explanation: String = "", impactNote: String = "", matchedAppName: String? = nil, isRunning: Bool = false,
                pid: Int? = nil, memoryBytes: Int64 = 0, cpuPercent: Double = 0, runAtLoad: Bool = false, fileSize: Int64 = 0, isSelected: Bool = false) {
        self.id = id; self.label = label; self.friendlyName = friendlyName ?? label; self.systemSettingsName = systemSettingsName
        self.plistURL = plistURL; self.executablePath = executablePath; self.executableExists = executableExists
        self.associatedBundleIDs = associatedBundleIDs; self.scope = scope; self.status = status
        self.recommendation = recommendation; self.explanation = explanation; self.impactNote = impactNote
        self.matchedAppName = matchedAppName; self.isRunning = isRunning; self.pid = pid; self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent; self.runAtLoad = runAtLoad; self.fileSize = fileSize; self.isSelected = isSelected
    }
}

public enum MemoryPressureLevel: String, Sendable, Equatable, Codable { case normal = "正常", warning = "偏高", critical = "緊繃" }

public struct RunningAppMetadata: Sendable, Hashable {
    public let pid: Int32; public let localizedName, bundleIdentifier, bundlePath: String?
    public init(pid: Int32, localizedName: String?, bundleIdentifier: String?, bundlePath: String?) {
        self.pid = pid; self.localizedName = localizedName; self.bundleIdentifier = bundleIdentifier; self.bundlePath = bundlePath
    }
}

public struct ProcessUsageItem: Identifiable, Hashable, Sendable {
    public let id, pid: Int32; public let name, commandName: String; public let bundleIdentifier, appPath: String?
    public let cpuPercent: Double; public let memoryBytes: Int64; public let isProtectedSystemProcess: Bool
    public init(pid: Int32, name: String, commandName: String, bundleIdentifier: String? = nil, appPath: String? = nil,
                cpuPercent: Double, memoryBytes: Int64, isProtectedSystemProcess: Bool) {
        self.id = pid; self.pid = pid; self.name = name; self.commandName = commandName; self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath; self.cpuPercent = cpuPercent; self.memoryBytes = memoryBytes; self.isProtectedSystemProcess = isProtectedSystemProcess
    }
    public var isHighCPU: Bool { cpuPercent >= 80.0 }
}

public struct SystemMetrics: Sendable, Equatable {
    public let timestamp: Date; public let cpuUsagePercent, cpuUserPercent, cpuSystemPercent: Double
    public let totalMemoryBytes, usedMemoryBytes, activeMemoryBytes, wiredMemoryBytes, compressedMemoryBytes, freeMemoryBytes, swapUsedBytes, swapTotalBytes: UInt64
    public let memoryPressure: MemoryPressureLevel
    public let totalDiskBytes, availableDiskBytes, usedDiskBytes, purgeableDiskBytes: Int64; public let uptimeSeconds: TimeInterval
    public init(timestamp: Date = Date(), cpuUsagePercent: Double = 0, cpuUserPercent: Double = 0, cpuSystemPercent: Double = 0,
                totalMemoryBytes: UInt64 = 0, usedMemoryBytes: UInt64 = 0, activeMemoryBytes: UInt64 = 0, wiredMemoryBytes: UInt64 = 0,
                compressedMemoryBytes: UInt64 = 0, freeMemoryBytes: UInt64 = 0, swapUsedBytes: UInt64 = 0, swapTotalBytes: UInt64 = 0,
                memoryPressure: MemoryPressureLevel = .normal, totalDiskBytes: Int64 = 0, availableDiskBytes: Int64 = 0,
                usedDiskBytes: Int64 = 0, purgeableDiskBytes: Int64 = 0, uptimeSeconds: TimeInterval = 0) {
        self.timestamp = timestamp; self.cpuUsagePercent = cpuUsagePercent; self.cpuUserPercent = cpuUserPercent
        self.cpuSystemPercent = cpuSystemPercent; self.totalMemoryBytes = totalMemoryBytes; self.usedMemoryBytes = usedMemoryBytes
        self.activeMemoryBytes = activeMemoryBytes; self.wiredMemoryBytes = wiredMemoryBytes; self.compressedMemoryBytes = compressedMemoryBytes
        self.freeMemoryBytes = freeMemoryBytes; self.swapUsedBytes = swapUsedBytes; self.swapTotalBytes = swapTotalBytes
        self.memoryPressure = memoryPressure; self.totalDiskBytes = totalDiskBytes; self.availableDiskBytes = availableDiskBytes
        self.usedDiskBytes = usedDiskBytes; self.purgeableDiskBytes = purgeableDiskBytes; self.uptimeSeconds = uptimeSeconds
    }
    public var memoryUsageRatio: Double { totalMemoryBytes > 0 ? min(1, max(0, Double(usedMemoryBytes) / Double(totalMemoryBytes))) : 0 }
    public var diskUsageRatio: Double { totalDiskBytes > 0 ? min(1, max(0, Double(usedDiskBytes) / Double(totalDiskBytes))) : 0 }
    public static let empty = SystemMetrics()
}

public struct CleanOperationEntry: Identifiable, Sendable {
    public let id: UUID; public let timestamp: Date; public let originalURL: URL; public let trashedURL: URL?
    public let reclaimedBytes: Int64; public let succeeded: Bool; public let errorMessage: String?
    public init(id: UUID = UUID(), timestamp: Date = Date(), originalURL: URL, trashedURL: URL?, reclaimedBytes: Int64, succeeded: Bool, errorMessage: String? = nil) {
        self.id = id; self.timestamp = timestamp; self.originalURL = originalURL; self.trashedURL = trashedURL
        self.reclaimedBytes = reclaimedBytes; self.succeeded = succeeded; self.errorMessage = errorMessage
    }
}

public struct CleanBatchResult: Sendable {
    public let entries: [CleanOperationEntry]; public let totalReclaimedBytes: Int64; public let successCount, failureCount: Int
    public init(entries: [CleanOperationEntry]) {
        self.entries = entries
        self.totalReclaimedBytes = entries.filter(\.succeeded).reduce(0) { $0 + $1.reclaimedBytes }
        self.successCount = entries.filter(\.succeeded).count
        self.failureCount = entries.filter { !$0.succeeded }.count
    }
}

public enum FileTypeGroup: String, Sendable, CaseIterable, Identifiable, Codable {
    case code = "程式碼與文字"
    case documents = "文件與電子書"
    case video = "影片媒體"
    case audio = "音訊媒體"
    case images = "圖片與設計"
    case archives = "壓縮檔"
    case custom = "自訂副檔名"

    public var id: String { rawValue }
    public var sfSymbol: String {
        switch self {
        case .code: "chevron.left.forwardslash.chevron.right"
        case .documents: "doc.richtext"
        case .video: "film"
        case .audio: "music.note"
        case .images: "photo"
        case .archives: "archivebox"
        case .custom: "sparkle.magnifyingglass"
        }
    }
}

public struct FileAssociationItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileExtension: String
    public let utTypeIdentifier: String
    public let displayDescription: String
    public let group: FileTypeGroup
    public var defaultAppURL: URL?
    public var defaultAppName: String?
    public var candidateAppURLs: [URL]

    public init(
        fileExtension: String, utTypeIdentifier: String, displayDescription: String,
        group: FileTypeGroup, defaultAppURL: URL?, defaultAppName: String?, candidateAppURLs: [URL]
    ) {
        self.id = fileExtension.lowercased()
        self.fileExtension = fileExtension.lowercased()
        self.utTypeIdentifier = utTypeIdentifier
        self.displayDescription = displayDescription
        self.group = group
        self.defaultAppURL = defaultAppURL
        self.defaultAppName = defaultAppName
        self.candidateAppURLs = candidateAppURLs
    }
}
