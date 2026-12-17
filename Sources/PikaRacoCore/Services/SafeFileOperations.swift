import Darwin
import Foundation

public struct CommandSpec: Sendable, Equatable {
    public let executable: String; public let arguments: [String]
    public init(executable: String, arguments: [String]) { self.executable = executable; self.arguments = arguments }
}

public enum ShellRunner {
    public static func run(_ spec: CommandSpec) -> (status: Int32, stdout: String, stderr: String) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: spec.executable); p.arguments = spec.arguments; p.standardOutput = out; p.standardError = err
        do {
            try p.run()
            let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return (p.terminationStatus, String(data: o, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", String(data: e, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        } catch { return (-1, "", error.localizedDescription) }
    }
    public static func runAdminShell(_ cmd: String) -> (status: Int32, stdout: String, stderr: String) {
        let esc = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return run(CommandSpec(executable: "/usr/bin/osascript", arguments: ["-e", "do shell script \"\(esc)\" with administrator privileges"]))
    }
    public static func singleQuote(_ v: String) -> String { "'" + v.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

public struct PermissionService: Sendable {
    public init() {}
    public func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default, h = fm.homeDirectoryForCurrentUser
        let probes = [h.appendingPathComponent("Library/Safari/Bookmarks.plist").path, h.appendingPathComponent("Library/Safari").path, "/Library/Application Support/com.apple.TCC/TCC.db"]
        return probes.contains { fm.fileExists(atPath: $0) && fm.isReadableFile(atPath: $0) } || (try? fm.contentsOfDirectory(atPath: h.appendingPathComponent(".Trash").path)) != nil
    }
    public var fullDiskAccessSettingsURL: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")! }
    public var loginItemsSettingsURL: URL { URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")! }
}

public enum SafeFileError: LocalizedError, Sendable {
    case protectedPath(String), itemNotFound(String), alreadyInTrash(String), operationFailed(String)
    public var errorDescription: String? {
        switch self {
        case .protectedPath(let p): "基於安全保護機制，禁止刪除受保護路徑：\(p)"
        case .itemNotFound(let p): "找不到項目：\(p)"
        case .alreadyInTrash(let p): "項目已在垃圾桶中，請使用「清空垃圾桶」操作：\(p)"
        case .operationFailed(let r): "移至垃圾桶失敗：\(r)"
        }
    }
}

public struct SafeFileOperations: Sendable {
    private static let homeLower = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path.lowercased()
    private static let trashLower = canonicalLowerPath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    private static let exactProtected: Set<String> = [
        "/", "/system", "/usr", "/bin", "/sbin", "/dev", "/cores", "/etc", "/var", "/tmp", "/private", "/private/etc", "/private/var", "/private/tmp",
        "/applications", "/users", "/volumes", "/library", "/library/launchagents", "/library/launchdaemons", "/library/privilegedhelpertools",
        "/library/preferences", "/library/application support", "/library/caches", "/library/extensions", "/library/frameworks", "/library/security",
        homeLower, "\(homeLower)/desktop", "\(homeLower)/documents", "\(homeLower)/downloads", "\(homeLower)/pictures", "\(homeLower)/music",
        "\(homeLower)/movies", "\(homeLower)/public", "\(homeLower)/library", "\(homeLower)/library/caches", "\(homeLower)/library/logs",
        "\(homeLower)/library/preferences", "\(homeLower)/library/application support", "\(homeLower)/library/containers", "\(homeLower)/library/group containers",
        "\(homeLower)/library/keychains", "\(homeLower)/library/launchagents", "\(homeLower)/library/saved application state",
        "\(homeLower)/library/developer", "\(homeLower)/library/developer/xcode", "\(homeLower)/.trash"
    ]
    private static let protectedPrefixes = ["/system/", "/usr/", "/bin/", "/sbin/", "/dev/", "/etc/", "/private/etc/", "/var/db/", "/private/var/db/", "/library/extensions/", "/library/security/", "\(homeLower)/library/keychains/"]
    private static let allowedAdminParents: Set<String> = ["/library/launchagents", "/library/launchdaemons", "/library/privilegedhelpertools"]

    public init() {}
    public static func canonicalLowerPath(_ url: URL) -> String {
        var p = url.standardizedFileURL.path; while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p.precomposedStringWithCanonicalMapping.lowercased()
    }
    public func isProtectedPath(_ url: URL) -> Bool {
        for p in [Self.canonicalLowerPath(url), Self.canonicalLowerPath(url.resolvingSymlinksInPath())] {
            if Self.exactProtected.contains(p) || Self.protectedPrefixes.contains(where: { p.hasPrefix($0) }) { return true }
        }
        return false
    }
    public func isInsideTrash(_ url: URL) -> Bool { let p = Self.canonicalLowerPath(url); return p == Self.trashLower || p.hasPrefix(Self.trashLower + "/") }

    public func isAllowedAdminTrashPath(_ url: URL) -> Bool {
        let raw = url.standardizedFileURL.path
        if raw.contains("\n") || raw.contains("\r") || raw.contains("\0") || url.absoluteString.localizedCaseInsensitiveContains("%00") || isProtectedPath(url) { return false }
        let low = Self.canonicalLowerPath(url), res = Self.canonicalLowerPath(url.resolvingSymlinksInPath())
        if res.hasPrefix("/system/") { return false }
        if low.hasPrefix("/applications/") && url.pathExtension.lowercased() == "app" {
            guard res.hasPrefix("/applications/"), !url.standardizedFileURL.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else { return false }
            if let bid = (NSDictionary(contentsOf: url.resolvingSymlinksInPath().appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleIdentifier"] as? String, bid.lowercased().hasPrefix("com.apple.") { return false }
            return true
        }
        let parent = Self.canonicalLowerPath(url.standardizedFileURL.deletingLastPathComponent())
        if Self.allowedAdminParents.contains(parent) {
            let resParent = Self.canonicalLowerPath(url.resolvingSymlinksInPath().deletingLastPathComponent())
            return (resParent == parent || Self.allowedAdminParents.contains(resParent)) && !url.lastPathComponent.lowercased().hasPrefix("com.apple.")
        }
        return false
    }

    public func moveItemToTrash(at url: URL, expectedSize: Int64 = 0) -> CleanOperationEntry {
        let std = url.standardizedFileURL; var st = stat()
        func fail(_ e: SafeFileError) -> CleanOperationEntry { CleanOperationEntry(originalURL: std, trashedURL: nil, reclaimedBytes: 0, succeeded: false, errorMessage: e.localizedDescription) }
        if isProtectedPath(std) { return fail(.protectedPath(std.path)) }
        if isInsideTrash(std) { return fail(.alreadyInTrash(std.path)) }
        guard lstat(std.path, &st) == 0 else { return fail(.itemNotFound(std.path)) }
        let sz = expectedSize > 0 ? expectedSize : DiskScanner.itemSizeSync(at: std); var resURL: NSURL?
        do { try FileManager.default.trashItem(at: std, resultingItemURL: &resURL); return CleanOperationEntry(originalURL: std, trashedURL: resURL as URL?, reclaimedBytes: sz, succeeded: true) }
        catch { return fail(.operationFailed(error.localizedDescription)) }
    }

    public func moveItemsToTrash(_ items: [(url: URL, size: Int64)], allowAdminFallback: Bool = false) async -> CleanBatchResult {
        await Task.detached(priority: .userInitiated) {
            let homeAgents = "\(Self.homeLower)/library/launchagents/"; var entries: [CleanOperationEntry] = [], needsAdmin: [(Int, URL, Int64)] = []
            for item in items where !Task.isCancelled {
                let std = item.url.standardizedFileURL
                if Self.canonicalLowerPath(std).hasPrefix(homeAgents) && std.pathExtension.lowercased() == "plist" { _ = ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: ["bootout", "gui/\(getuid())", std.path])) }
                let e = self.moveItemToTrash(at: std, expectedSize: item.size)
                if !e.succeeded && allowAdminFallback && self.isAllowedAdminTrashPath(std) { needsAdmin.append((entries.count, std, item.size)) }
                entries.append(e)
            }
            if !needsAdmin.isEmpty && !Task.isCancelled { for (i, r) in Self.moveAdminItemsToUserTrash(needsAdmin.map { ($0.1, $0.2) }).enumerated() where i < needsAdmin.count { entries[needsAdmin[i].0] = r } }
            return CleanBatchResult(entries: entries)
        }.value
    }

    public func removeBackgroundItems(_ items: [BackgroundLoginItem]) async -> CleanBatchResult { await moveItemsToTrash(items.map { ($0.plistURL, max(1, $0.fileSize)) }, allowAdminFallback: true) }
    public static func btmResetCommandSpec() -> CommandSpec { CommandSpec(executable: "/usr/bin/sfltool", arguments: ["resetbtm"]) }
    public func resetMacOSBTMDatabase() async -> (succeeded: Bool, message: String) {
        await Task.detached(priority: .userInitiated) {
            let r = ShellRunner.run(Self.btmResetCommandSpec())
            if r.status == 0 { return (true, "已重建 macOS 背景項目資料庫（\(r.stdout.isEmpty ? "Database reset" : r.stdout)）！請重新開啟「系統設定」或重新開機，已刪除軟體的幽靈紀錄將完全清除。") }
            if r.stderr.contains("-60006") || r.stderr.localizedCaseInsensitiveContains("canceled") { return (false, "已取消管理員授權。") }
            return (false, "無法重建 BTM 資料庫（\(r.stderr.isEmpty ? r.stdout : r.stderr)）。你也可以在終端機直接執行 `sfltool resetbtm`。")
        }.value
    }

    private static func moveAdminItemsToUserTrash(_ items: [(url: URL, size: Int64)]) -> [CleanOperationEntry] {
        let fm = FileManager.default, trashDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL, uid = getuid(), gid = getgid(), ts = Int(Date().timeIntervalSince1970)
        var planned: [(src: URL, dst: URL, sz: Int64)] = [], lines: [String] = []
        for (i, item) in items.enumerated() {
            let src = item.url.standardizedFileURL, sz = item.size > 0 ? item.size : DiskScanner.itemSizeSync(at: src)
            var dst = trashDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { let stem = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension; dst = trashDir.appendingPathComponent(ext.isEmpty ? "\(stem)_\(ts)_\(i)" : "\(stem)_\(ts)_\(i).\(ext)") }
            let qS = ShellRunner.singleQuote(src.path), qD = ShellRunner.singleQuote(dst.path), low = src.path.lowercased()
            if low.hasPrefix("/library/launchdaemons/") { lines.append("/bin/launchctl bootout system \(qS) 2>/dev/null || true") }
            else if low.hasPrefix("/library/launchagents/") { lines.append("/bin/launchctl bootout gui/\(uid) \(qS) 2>/dev/null || true") }
            lines.append("/bin/mv \(qS) \(qD) && /usr/sbin/chown -hR \(uid):\(gid) \(qD) 2>/dev/null || true"); planned.append((src, dst, sz))
        }
        let r = ShellRunner.runAdminShell(lines.joined(separator: "; ")), err = r.status == 0 ? nil : (r.stderr.isEmpty ? "已取消管理員授權或權限不足" : r.stderr)
        return planned.map { t in var s1 = stat(), s2 = stat(); return (lstat(t.src.path, &s1) != 0 && lstat(t.dst.path, &s2) == 0) ? CleanOperationEntry(originalURL: t.src, trashedURL: t.dst, reclaimedBytes: t.sz, succeeded: true) : CleanOperationEntry(originalURL: t.src, trashedURL: nil, reclaimedBytes: 0, succeeded: false, errorMessage: err ?? "需要管理員權限才能移至垃圾桶") }
    }
}
