import Darwin
import Foundation

// MARK: - Shared Subprocess Runner (eliminates duplicated Process/Pipe boilerplate)

public struct CommandSpec: Sendable, Equatable {
    public let executable: String
    public let arguments: [String]
    public init(executable: String, arguments: [String]) {
        self.executable = executable; self.arguments = arguments
    }
}

public enum ShellRunner {
    public static func run(_ spec: CommandSpec) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executable)
        process.arguments = spec.arguments
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    public static func runAdminShell(_ shellCommand: String) -> (status: Int32, stdout: String, stderr: String) {
        let escaped = shellCommand.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return run(CommandSpec(executable: "/usr/bin/osascript", arguments: ["-e", "do shell script \"\(escaped)\" with administrator privileges"]))
    }

    public static func singleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Safe File Operations (Formally Hardened against Invariants I1, I2, I6)

public enum SafeFileError: LocalizedError, Sendable {
    case protectedPath(String)
    case itemNotFound(String)
    case alreadyInTrash(String)
    case operationFailed(String)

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
    public init() {}

    /// Canonicalizes a path for case-insensitive APFS comparison (fixes Counterexamples #1 & #2).
    public static func canonicalLowerPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path.lowercased()
    }

    /// Formally hardened check (Invariant I1):
    /// Case-insensitive (APFS safe), trailing-slash normalized, symlink-alias aware (/etc, /var, /tmp -> /private/...),
    /// and checks resolved target when the path is a symlink into a protected subtree.
    public func isProtectedPath(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path.lowercased()
        let candidates: [String] = [
            Self.canonicalLowerPath(url),
            Self.canonicalLowerPath(url.resolvingSymlinksInPath())
        ]

        let exactProtected: Set<String> = [
            "/", "/system", "/usr", "/bin", "/sbin", "/etc", "/var", "/tmp", "/private",
            "/private/etc", "/private/var", "/private/tmp",
            "/library", "/library/launchagents", "/library/launchdaemons", "/library/privilegedhelpertools",
            "/applications", "/users", "/volumes",
            home, "\(home)/desktop", "\(home)/documents", "\(home)/downloads",
            "\(home)/pictures", "\(home)/music", "\(home)/movies", "\(home)/public",
            "\(home)/library", "\(home)/library/caches", "\(home)/library/logs",
            "\(home)/library/preferences", "\(home)/library/application support",
            "\(home)/library/containers", "\(home)/library/group containers",
            "\(home)/library/keychains", "\(home)/library/launchagents",
            "\(home)/library/saved application state", "\(home)/library/developer",
            "\(home)/library/developer/xcode", "\(home)/.trash"
        ]

        let protectedPrefixes: [String] = [
            "/system/", "/usr/", "/bin/", "/sbin/",
            "/etc/", "/private/etc/", "/var/db/", "/private/var/db/",
            "\(home)/library/keychains/"
        ]

        for p in candidates {
            if exactProtected.contains(p) { return true }
            if protectedPrefixes.contains(where: { p.hasPrefix($0) }) { return true }
        }
        return false
    }

    public func isInsideTrash(_ url: URL) -> Bool {
        let p = Self.canonicalLowerPath(url)
        let trash = Self.canonicalLowerPath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        return p == trash || p.hasPrefix(trash + "/")
    }

    /// Formally hardened admin allowlist (Invariant I2 — fixes Counterexample #3):
    /// - Rejects any protected path OR symlink resolving into /System (e.g. /Applications/Safari.app)
    /// - Rejects nested .app inside another .app bundle
    /// - Requires direct child inside /Library/LaunchAgents, /Library/LaunchDaemons, or /Library/PrivilegedHelperTools
    /// - Rejects com.apple.* identifiers
    public func isAllowedAdminTrashPath(_ url: URL) -> Bool {
        let rawPath = url.standardizedFileURL.path
        if rawPath.contains("\n") || rawPath.contains("\r") || rawPath.contains("\0") { return false }
        if isProtectedPath(url) { return false }

        let lower = Self.canonicalLowerPath(url)
        let resolvedLower = Self.canonicalLowerPath(url.resolvingSymlinksInPath())
        if resolvedLower.hasPrefix("/system/") { return false }

        // 1. Third-party .app bundles in /Applications (not nested inside another .app, not com.apple.*)
        if lower.hasPrefix("/applications/") && url.pathExtension.lowercased() == "app" {
            let parentComponents = url.standardizedFileURL.deletingLastPathComponent().pathComponents
            if parentComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) { return false }
            let infoURL = url.resolvingSymlinksInPath().appendingPathComponent("Contents/Info.plist")
            if let bid = (NSDictionary(contentsOf: infoURL) as? [String: Any])?["CFBundleIdentifier"] as? String,
               bid.lowercased().hasPrefix("com.apple.") {
                return false
            }
            return true
        }

        // 2. Direct third-party children of /Library/LaunchAgents, /Library/LaunchDaemons, /Library/PrivilegedHelperTools
        let allowedParents: Set<String> = [
            "/library/launchagents", "/library/launchdaemons", "/library/privilegedhelpertools"
        ]
        let parentLower = Self.canonicalLowerPath(url.standardizedFileURL.deletingLastPathComponent())
        if allowedParents.contains(parentLower) {
            return !url.lastPathComponent.lowercased().hasPrefix("com.apple.")
        }
        return false
    }

    /// Safely moves a single URL to macOS Trash. Never invokes removeItem/unlink/rm (Invariant I6).
    public func moveItemToTrash(at url: URL, expectedSize: Int64 = 0) -> CleanOperationEntry {
        let fm = FileManager.default
        let standardized = url.standardizedFileURL

        if isProtectedPath(standardized) {
            return CleanOperationEntry(originalURL: standardized, trashedURL: nil, reclaimedBytes: 0, succeeded: false,
                                       errorMessage: SafeFileError.protectedPath(standardized.path).localizedDescription)
        }
        if isInsideTrash(standardized) {
            return CleanOperationEntry(originalURL: standardized, trashedURL: nil, reclaimedBytes: 0, succeeded: false,
                                       errorMessage: SafeFileError.alreadyInTrash(standardized.path).localizedDescription)
        }
        guard fm.fileExists(atPath: standardized.path) else {
            return CleanOperationEntry(originalURL: standardized, trashedURL: nil, reclaimedBytes: 0, succeeded: false,
                                       errorMessage: SafeFileError.itemNotFound(standardized.path).localizedDescription)
        }

        let actualSize = expectedSize > 0 ? expectedSize : DiskScanner.itemSizeSync(at: standardized)
        var resultingURL: NSURL?
        do {
            try fm.trashItem(at: standardized, resultingItemURL: &resultingURL)
            return CleanOperationEntry(originalURL: standardized, trashedURL: resultingURL as URL?, reclaimedBytes: actualSize, succeeded: true)
        } catch {
            return CleanOperationEntry(originalURL: standardized, trashedURL: nil, reclaimedBytes: 0, succeeded: false,
                                       errorMessage: SafeFileError.operationFailed(error.localizedDescription).localizedDescription)
        }
    }

    public func moveItemsToTrash(_ items: [(url: URL, size: Int64)], allowAdminFallback: Bool = false) async -> CleanBatchResult {
        await Task.detached(priority: .userInitiated) {
            let homeLaunchAgents = Self.canonicalLowerPath(
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
            )
            var entries: [CleanOperationEntry] = []
            entries.reserveCapacity(items.count)
            var needsAdmin: [(index: Int, url: URL, size: Int64)] = []

            for item in items {
                if Task.isCancelled { break }
                let standardized = item.url.standardizedFileURL
                if Self.canonicalLowerPath(standardized).hasPrefix(homeLaunchAgents + "/")
                    && standardized.pathExtension.lowercased() == "plist" {
                    _ = ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: ["bootout", "gui/\(getuid())", standardized.path]))
                }
                let entry = self.moveItemToTrash(at: standardized, expectedSize: item.size)
                if !entry.succeeded && allowAdminFallback && self.isAllowedAdminTrashPath(standardized) {
                    needsAdmin.append((entries.count, standardized, item.size))
                }
                entries.append(entry)
            }

            if !needsAdmin.isEmpty && !Task.isCancelled {
                let adminResults = Self.moveAdminItemsToUserTrash(needsAdmin.map { ($0.url, $0.size) })
                for (offset, res) in adminResults.enumerated() where offset < needsAdmin.count {
                    entries[needsAdmin[offset].index] = res
                }
            }
            return CleanBatchResult(entries: entries)
        }.value
    }

    public func removeBackgroundItems(_ items: [BackgroundLoginItem]) async -> CleanBatchResult {
        await moveItemsToTrash(items.map { ($0.plistURL, max(1, $0.fileSize)) }, allowAdminFallback: true)
    }

    /// Direct command spec for BTM reset (Bug #3 guard: MUST run directly in user Aqua GUI session, NEVER via osascript admin!).
    public static func btmResetCommandSpec() -> CommandSpec {
        CommandSpec(executable: "/usr/bin/sfltool", arguments: ["resetbtm"])
    }

    public func resetMacOSBTMDatabase() async -> (succeeded: Bool, message: String) {
        await Task.detached(priority: .userInitiated) {
            let res = ShellRunner.run(Self.btmResetCommandSpec())
            if res.status == 0 {
                return (true, "已重建 macOS 背景項目資料庫（\(res.stdout.isEmpty ? "Database reset" : res.stdout)）！請重新開啟「系統設定」或重新開機，已刪除軟體的幽靈紀錄將完全清除。")
            } else if res.stderr.contains("-60006") || res.stderr.localizedCaseInsensitiveContains("canceled") {
                return (false, "已取消管理員授權。")
            } else {
                let detail = res.stderr.isEmpty ? res.stdout : res.stderr
                return (false, "無法重建 BTM 資料庫（\(detail)）。你也可以在終端機直接執行 `sfltool resetbtm`。")
            }
        }.value
    }

    private static func moveAdminItemsToUserTrash(_ items: [(url: URL, size: Int64)]) -> [CleanOperationEntry] {
        let fm = FileManager.default
        let trashDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL
        let uid = getuid(), gid = getgid(), ts = Int(Date().timeIntervalSince1970)

        var planned: [(source: URL, dest: URL, size: Int64)] = []
        var lines: [String] = []

        for (idx, item) in items.enumerated() {
            let src = item.url.standardizedFileURL
            let actualSize = item.size > 0 ? item.size : DiskScanner.itemSizeSync(at: src)
            var dst = trashDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) {
                let stem = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
                dst = trashDir.appendingPathComponent(ext.isEmpty ? "\(stem)_\(ts)_\(idx)" : "\(stem)_\(ts)_\(idx).\(ext)")
            }
            let qSrc = ShellRunner.singleQuote(src.path), qDst = ShellRunner.singleQuote(dst.path)
            if src.path.lowercased().hasPrefix("/library/launchdaemons/") {
                lines.append("/bin/launchctl bootout system \(qSrc) 2>/dev/null || true")
            } else if src.path.lowercased().hasPrefix("/library/launchagents/") {
                lines.append("/bin/launchctl bootout gui/\(uid) \(qSrc) 2>/dev/null || true")
            }
            lines.append("/bin/mv \(qSrc) \(qDst) && /usr/sbin/chown -R \(uid):\(gid) \(qDst) 2>/dev/null || true")
            planned.append((src, dst, actualSize))
        }

        let res = ShellRunner.runAdminShell(lines.joined(separator: "; "))
        let errMsg = res.status == 0 ? nil : (res.stderr.isEmpty ? "已取消管理員授權或權限不足" : res.stderr)

        return planned.map { t in
            if !fm.fileExists(atPath: t.source.path) && fm.fileExists(atPath: t.dest.path) {
                return CleanOperationEntry(originalURL: t.source, trashedURL: t.dest, reclaimedBytes: t.size, succeeded: true)
            }
            return CleanOperationEntry(originalURL: t.source, trashedURL: nil, reclaimedBytes: 0, succeeded: false,
                                       errorMessage: errMsg ?? "需要管理員權限才能移至垃圾桶")
        }
    }
}
