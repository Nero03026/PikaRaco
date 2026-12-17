import Foundation

public struct AppUninstallerService: Sendable {
    public init() {}

    public func scanInstalledApps(runningBundleIDs: Set<String> = []) async -> [InstalledApp] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            let libraryLocations: [(String, URL)] = [
                ("應用程式支援", home.appendingPathComponent("Library/Application Support")),
                ("快取檔案", home.appendingPathComponent("Library/Caches")),
                ("偏好設定", home.appendingPathComponent("Library/Preferences")),
                ("暫存狀態", home.appendingPathComponent("Library/Saved Application State")),
                ("日誌紀錄", home.appendingPathComponent("Library/Logs")),
                ("沙盒容器", home.appendingPathComponent("Library/Containers")),
                ("群組容器", home.appendingPathComponent("Library/Group Containers")),
                ("WebKit 資料", home.appendingPathComponent("Library/WebKit")),
                ("HTTP 儲存", home.appendingPathComponent("Library/HTTPStorages")),
                ("使用者背景代理", home.appendingPathComponent("Library/LaunchAgents")),
                ("全域背景代理", URL(fileURLWithPath: "/Library/LaunchAgents")),
                ("系統常駐服務", URL(fileURLWithPath: "/Library/LaunchDaemons")),
                ("特權輔助工具", URL(fileURLWithPath: "/Library/PrivilegedHelperTools"))
            ]

            let indexed = libraryLocations.flatMap { kind, dir in
                fm.fileExists(atPath: dir.path)
                    ? DiskScanner.immediateChildren(at: dir).map { (kind: kind, url: $0, lower: $0.lastPathComponent.lowercased()) }
                    : []
            }

            var appURLs: [URL] = []
            var seen: Set<String> = []
            for root in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] where fm.fileExists(atPath: root.path) {
                for item in DiskScanner.immediateChildren(at: root) {
                    if item.pathExtension == "app" {
                        if seen.insert(item.standardizedFileURL.path).inserted { appURLs.append(item) }
                    } else if let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]),
                              vals.isDirectory == true, vals.isPackage != true, vals.isSymbolicLink != true {
                        for sub in DiskScanner.immediateChildren(at: item) where sub.pathExtension == "app" {
                            if seen.insert(sub.standardizedFileURL.path).inserted { appURLs.append(sub) }
                        }
                    }
                }
            }

            let lowerRunning = Set(runningBundleIDs.map { $0.lowercased() })
            struct RawApp { let name: String; let bid: String?; let ver: String?; let url: URL; let running: Bool; let matched: [(String, URL)] }

            let rawApps: [RawApp] = appURLs.compactMap { url in
                let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
                let bid = plist?["CFBundleIdentifier"] as? String
                let name = (plist?["CFBundleDisplayName"] as? String) ?? (plist?["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
                if let bid, bid.hasPrefix("com.apple.") || bid == "com.pikaraco.cleaner" { return nil }
                if name == "PikaRaco" { return nil }
                let matched = Self.matchRelated(appName: name, bundleID: bid, indexed: indexed)
                let running = bid.map { lowerRunning.contains($0.lowercased()) } ?? false
                return RawApp(name: name, bid: bid, ver: plist?["CFBundleShortVersionString"] as? String, url: url, running: running, matched: matched)
            }

            // Compute ALL app bundle sizes + ALL related file sizes in one parallel sweep!
            let allURLs = rawApps.map(\.url) + rawApps.flatMap { $0.matched.map(\.1) }
            let allSizes = DiskScanner.parallelSizes(for: allURLs)
            var sizeIdx = rawApps.count

            return rawApps.enumerated().map { idx, raw in
                let related = raw.matched.map { kind, url -> AppRelatedFile in
                    let s = allSizes[sizeIdx]; sizeIdx += 1
                    return AppRelatedFile(url: url, size: s, kind: kind, isSelected: true)
                }.sorted { $0.size > $1.size }
                return InstalledApp(name: raw.name, bundleIdentifier: raw.bid, version: raw.ver,
                                    appURL: raw.url, appSize: allSizes[idx], relatedFiles: related, isRunning: raw.running)
            }.sorted { $0.totalSize > $1.totalSize }
        }.value
    }

    private static func matchRelated(appName: String, bundleID: String?, indexed: [(kind: String, url: URL, lower: String)]) -> [(String, URL)] {
        let lowerName = appName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = lowerName.replacingOccurrences(of: " ", with: "")
        let lowerBid = bundleID?.lowercased()
        var out: [(String, URL)] = []
        var seen: Set<String> = []

        for e in indexed {
            var hit = false
            if let bid = lowerBid, !bid.isEmpty {
                hit = e.lower == bid || e.lower == "\(bid).plist" || e.lower == "\(bid).savedstate" || e.lower.hasPrefix("\(bid).") || e.lower.hasSuffix(".\(bid)")
            }
            if !hit && lowerName.count >= 4 {
                hit = e.lower == lowerName || e.lower == compact || e.lower == "\(lowerName).plist"
            }
            if hit && seen.insert(e.url.standardizedFileURL.path).inserted {
                out.append((e.kind, e.url))
            }
        }
        return out
    }
}
