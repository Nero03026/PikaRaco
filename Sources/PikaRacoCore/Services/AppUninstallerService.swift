import Foundation

public struct AppUninstallerService: Sendable {
    public init() {}

    public func scanInstalledApps(runningBundleIDs: Set<String> = []) async -> [InstalledApp] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default, h = fm.homeDirectoryForCurrentUser, safeOps = SafeFileOperations()
            let locs: [(String, URL)] = [
                ("應用程式支援", h.appendingPathComponent("Library/Application Support")), ("快取檔案", h.appendingPathComponent("Library/Caches")),
                ("偏好設定", h.appendingPathComponent("Library/Preferences")), ("暫存狀態", h.appendingPathComponent("Library/Saved Application State")),
                ("日誌紀錄", h.appendingPathComponent("Library/Logs")), ("沙盒容器", h.appendingPathComponent("Library/Containers")),
                ("群組容器", h.appendingPathComponent("Library/Group Containers")), ("WebKit 資料", h.appendingPathComponent("Library/WebKit")),
                ("HTTP 儲存", h.appendingPathComponent("Library/HTTPStorages")), ("使用者背景代理", h.appendingPathComponent("Library/LaunchAgents")),
                ("全域背景代理", URL(fileURLWithPath: "/Library/LaunchAgents")), ("系統常駐服務", URL(fileURLWithPath: "/Library/LaunchDaemons")),
                ("特權輔助工具", URL(fileURLWithPath: "/Library/PrivilegedHelperTools"))
            ]
            let indexed = locs.flatMap { k, d in fm.fileExists(atPath: d.path) ? DiskScanner.immediateChildren(at: d).map { (kind: k, url: $0, lower: $0.lastPathComponent.lowercased()) } : [] }
            let lowerRun = Set(runningBundleIDs.map { $0.lowercased() })
            struct Raw { let name: String; let bid, ver: String?; let url: URL; let run: Bool; let rel: [(String, URL)] }
            let raw: [Raw] = DiskScanner.discoverApps(in: [URL(fileURLWithPath: "/Applications"), h.appendingPathComponent("Applications")]).compactMap { u in
                guard !safeOps.isProtectedPath(u), !SafeFileOperations.canonicalLowerPath(u.resolvingSymlinksInPath()).hasPrefix("/system/") else { return nil }
                let p = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")) as? [String: Any], bid = p?["CFBundleIdentifier"] as? String
                let name = (p?["CFBundleDisplayName"] as? String) ?? (p?["CFBundleName"] as? String) ?? u.deletingPathExtension().lastPathComponent
                if let lb = bid?.lowercased(), lb.hasPrefix("com.apple.") || lb == "com.pikaraco.cleaner" { return nil }
                guard name.lowercased() != "pikaraco" else { return nil }
                return Raw(name: name, bid: bid, ver: p?["CFBundleShortVersionString"] as? String, url: u, run: bid.map { lowerRun.contains($0.lowercased()) } ?? false, rel: Self.matchRelated(appName: name, bundleID: bid, indexed: indexed, safeOps: safeOps))
            }
            let sizes = DiskScanner.parallelSizes(for: raw.map(\.url) + raw.flatMap { $0.rel.map(\.1) }); var idx = raw.count
            return raw.enumerated().map { i, r in
                let rel = r.rel.map { k, u -> AppRelatedFile in defer { idx += 1 }; return AppRelatedFile(url: u, size: sizes[idx], kind: k) }.sorted { $0.size > $1.size }
                return InstalledApp(name: r.name, bundleIdentifier: r.bid, version: r.ver, appURL: r.url, appSize: sizes[i], relatedFiles: rel, isRunning: r.run)
            }.sorted { $0.totalSize > $1.totalSize }
        }.value
    }

    private static func matchRelated(appName: String, bundleID: String?, indexed: [(kind: String, url: URL, lower: String)], safeOps: SafeFileOperations) -> [(String, URL)] {
        let ln = appName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), cmp = ln.replacingOccurrences(of: " ", with: ""), lb = bundleID?.lowercased()
        var out: [(String, URL)] = [], seen: Set<String> = []
        for e in indexed {
            let hit = (lb.map { !$0.isEmpty && (e.lower == $0 || e.lower == "\($0).plist" || e.lower == "\($0).savedstate" || e.lower.hasPrefix("\($0).") || e.lower.hasSuffix(".\($0)")) } ?? false)
                || (ln.count >= 4 && (e.lower == ln || e.lower == cmp || e.lower == "\(ln).plist"))
            if hit && !safeOps.isProtectedPath(e.url) && seen.insert(e.url.standardizedFileURL.path).inserted { out.append((e.kind, e.url)) }
        }
        return out
    }
}
