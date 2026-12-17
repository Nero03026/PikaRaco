import Darwin
import Foundation

public struct InstalledAppCatalog: Sendable {
    public let bundleIDToName: [String: String]
    public let appNameToDisplay: [String: String]
    public let appBundlePaths: Set<String>

    public init(bundleIDToName: [String: String], appNameToDisplay: [String: String], appBundlePaths: Set<String>) {
        self.bundleIDToName = bundleIDToName; self.appNameToDisplay = appNameToDisplay; self.appBundlePaths = appBundlePaths
    }

    public func matchApp(forBundleIDOrLabel identifier: String, executablePath: String? = nil) -> String? {
        let lower = identifier.lowercased()
        let lowerExec = executablePath?.lowercased() ?? ""

        if let exact = bundleIDToName[lower] { return exact }
        if let hit = bundleIDToName.first(where: { lower.hasPrefix($0.key + ".") || $0.key.hasPrefix(lower + ".") }) {
            return hit.value
        }

        if !lowerExec.isEmpty {
            for (lowerName, display) in appNameToDisplay where lowerName.count >= 5 {
                let compact = lowerName.replacingOccurrences(of: " ", with: "")
                if lowerExec.contains("/\(compact).") || lowerExec.contains("/\(compact)/")
                    || lowerExec.contains("/\(lowerName).") || lowerExec.contains("/\(lowerName)/") {
                    return display
                }
            }
        }

        let parts = lower.split(separator: ".").map(String.init)
        let broadVendors: Set<String> = ["google", "microsoft", "adobe", "apple", "meta", "amazon", "jetbrains", "github"]
        if parts.count >= 2, parts[1].count >= 4, !broadVendors.contains(parts[1]) {
            let vendor = parts[1]
            if let hit = bundleIDToName.first(where: {
                let p = $0.key.split(separator: ".").map(String.init)
                return p.count >= 2 && p[0] == parts[0] && p[1] == vendor
            }) { return hit.value }

            if vendor.count >= 6 {
                for (lowerName, display) in appNameToDisplay {
                    let firstWord = lowerName.split(separator: " ").first.map(String.init) ?? lowerName
                    if firstWord == vendor || lowerName.replacingOccurrences(of: " ", with: "") == vendor { return display }
                }
            }
        }

        for (lowerName, display) in appNameToDisplay where lowerName.count >= 5 {
            let compact = lowerName.replacingOccurrences(of: " ", with: "")
            if lower.contains(".\(compact).") || lower.hasSuffix(".\(compact)") || lower == compact { return display }
        }
        return nil
    }
}

public struct BackgroundItemsScanner: Sendable {
    public init() {}

    public func scan(statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]) async -> [BackgroundLoginItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let catalog = Self.buildInstalledAppCatalog()
            let running = Self.queryRunningLaunchctlServices()

            let locations: [(BackgroundItemScope, URL, Bool)] = [
                (.userLaunchAgent, home.appendingPathComponent("Library/LaunchAgents"), true),
                (.globalLaunchAgent, URL(fileURLWithPath: "/Library/LaunchAgents"), true),
                (.globalLaunchDaemon, URL(fileURLWithPath: "/Library/LaunchDaemons"), true),
                (.privilegedHelper, URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), false)
            ]

            var items: [BackgroundLoginItem] = []
            for (scope, dir, isPlistDir) in locations where fm.fileExists(atPath: dir.path) {
                for child in DiskScanner.immediateChildren(at: dir) where !child.lastPathComponent.hasPrefix(".") {
                    if isPlistDir {
                        guard child.pathExtension.lowercased() == "plist" else { continue }
                        if let parsed = Self.parseLaunchPlist(at: child, scope: scope, catalog: catalog, runningServices: running, statsByPID: statsByPID) {
                            items.append(parsed)
                        }
                    } else {
                        let name = child.lastPathComponent
                        guard !name.lowercased().hasPrefix("com.apple.") else { continue }
                        let matched = catalog.matchApp(forBundleIDOrLabel: name, executablePath: child.path)
                        let status: BackgroundItemStatus = matched != nil ? .installedApp : .unmatchedBackground
                        let pid = running[name]
                        let stat = pid.flatMap { statsByPID[Int32($0)] }
                        let advice = Self.generateAdvice(label: name, executablePath: child.path, status: status, matchedAppName: matched, isRunning: pid != nil)
                        items.append(BackgroundLoginItem(
                            label: name, friendlyName: advice.friendly, systemSettingsName: name, plistURL: child,
                            executablePath: child.path, executableExists: true, scope: scope, status: status,
                            recommendation: advice.rec, explanation: advice.exp, impactNote: advice.impact,
                            matchedAppName: matched, isRunning: pid != nil, pid: pid,
                            memoryBytes: stat?.memoryBytes ?? 0, cpuPercent: stat?.cpu ?? 0,
                            fileSize: DiskScanner.itemSizeSync(at: child)
                        ))
                    }
                }
            }

            let rank: [RemovalRecommendation: Int] = [.safeToRemove: 0, .removableIfUnused: 1, .keepRecommended: 2]
            return items.sorted { (rank[$0.recommendation] ?? 9, $0.label.lowercased()) < (rank[$1.recommendation] ?? 9, $1.label.lowercased()) }
        }.value
    }

    public static func parseLaunchPlist(
        at url: URL, scope: BackgroundItemScope, catalog: InstalledAppCatalog,
        runningServices: [String: Int], statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]
    ) -> BackgroundLoginItem? {
        guard let dict = NSDictionary(contentsOf: url) as? [String: Any] else { return nil }
        let label = (dict["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
        guard !label.lowercased().hasPrefix("com.apple.") else { return nil }

        let program = dict["Program"] as? String
        let args = (dict["ProgramArguments"] as? [String]) ?? []
        let bundleProgram = dict["BundleProgram"] as? String
        let associatedIDs = (dict["AssociatedBundleIdentifiers"] as? [String])
            ?? (dict["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []

        let executablePath = (program ?? args.first ?? bundleProgram).map { ($0 as NSString).expandingTildeInPath }
        let allPaths = ([program, bundleProgram].compactMap { $0 } + args).map { ($0 as NSString).expandingTildeInPath }
        let referencedApp = allPaths.compactMap { path -> String? in
            guard let r = path.range(of: ".app") else { return nil }
            let sub = String(path[..<r.upperBound])
            return sub.hasPrefix("/") ? sub : nil
        }.first

        let exists = executablePath.map { !$0.hasPrefix("/") || FileManager.default.fileExists(atPath: $0) } ?? true
        let (status, matched) = classifyItem(label: label, executablePath: executablePath, executableExists: exists,
                                             referencedAppPath: referencedApp, associatedBundleIDs: associatedIDs, catalog: catalog)

        let pid = runningServices[label]
        let stat = pid.flatMap { statsByPID[Int32($0)] }
        let advice = generateAdvice(label: label, executablePath: executablePath, status: status, matchedAppName: matched, isRunning: pid != nil)

        return BackgroundLoginItem(
            label: label, friendlyName: advice.friendly,
            systemSettingsName: executablePath.map { URL(fileURLWithPath: $0).lastPathComponent },
            plistURL: url, executablePath: executablePath, executableExists: exists, associatedBundleIDs: associatedIDs,
            scope: scope, status: status, recommendation: advice.rec, explanation: advice.exp, impactNote: advice.impact,
            matchedAppName: matched, isRunning: pid != nil, pid: pid,
            memoryBytes: stat?.memoryBytes ?? 0, cpuPercent: stat?.cpu ?? 0,
            runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false, fileSize: DiskScanner.itemSizeSync(at: url),
            isSelected: status.isConfirmedOrphan
        )
    }

    public static func classifyItem(
        label: String, executablePath: String?, executableExists: Bool,
        referencedAppPath: String?, associatedBundleIDs: [String], catalog: InstalledAppCatalog
    ) -> (BackgroundItemStatus, String?) {
        let lower = label.lowercased(), lowerExec = executablePath?.lowercased() ?? ""
        if let appPath = referencedAppPath {
            let std = URL(fileURLWithPath: appPath).standardizedFileURL.path
            let name = URL(fileURLWithPath: std).deletingPathExtension().lastPathComponent
            return (catalog.appBundlePaths.contains(std) || FileManager.default.fileExists(atPath: std))
                ? (.installedApp, name) : (.orphanedAppRemoved, nil)
        }
        if let exec = executablePath, exec.hasPrefix("/"), !executableExists { return (.orphanedMissingExecutable, nil) }
        if lower.hasPrefix("homebrew.mxcl.") || lowerExec.hasPrefix("/opt/homebrew/") || lowerExec.hasPrefix("/usr/local/opt/") {
            return (.homebrewService, nil)
        }
        if !associatedBundleIDs.isEmpty {
            for bid in associatedBundleIDs {
                if let m = catalog.matchApp(forBundleIDOrLabel: bid, executablePath: executablePath) { return (.installedApp, m) }
            }
            return (.orphanedAppRemoved, nil)
        }
        if let m = catalog.matchApp(forBundleIDOrLabel: label, executablePath: executablePath) { return (.installedApp, m) }
        if (lower.hasPrefix("com.google.googleupdater") || lower.hasPrefix("com.google.keystone")),
           catalog.bundleIDToName["com.google.chrome"] != nil { return (.installedApp, "Google Chrome") }
        return (.unmatchedBackground, nil)
    }

    private static func generateAdvice(
        label: String, executablePath: String?, status: BackgroundItemStatus, matchedAppName: String?, isRunning: Bool
    ) -> (friendly: String, rec: RemovalRecommendation, exp: String, impact: String) {
        let lower = label.lowercased()
        switch status {
        case .orphanedAppRemoved:
            return ("\(label)（已刪除軟體殘留）", .safeToRemove,
                    "此背景服務指向的應用程式已經從電腦移除，只剩下空的開機設定檔。",
                    "移除完全安全、無任何副作用，可讓系統「登入項目」清單更乾淨。")
        case .orphanedMissingExecutable:
            return ("\(label)（遺失執行檔）", .safeToRemove,
                    "設定檔指定的執行程式已不存在於磁碟中，開機時只會嘗試啟動失敗。",
                    "移除完全安全，可避免系統背景重複嘗試啟動無效服務。")
        case .homebrewService:
            let svc = label.replacingOccurrences(of: "homebrew.mxcl.", with: "")
            let descMap: [(String, String)] = [
                ("php", "PHP-FPM 網頁後端"), ("mysql", "MySQL 資料庫"), ("mariadb", "MariaDB 資料庫"),
                ("postgres", "PostgreSQL 資料庫"), ("redis", "Redis 快取"), ("httpd", "Apache 伺服器"),
                ("nginx", "Nginx 伺服器"), ("dnsmasq", "本機 DNS 代理"), ("mongo", "MongoDB 資料庫")
            ]
            let desc = descMap.first { svc.lowercased().hasPrefix($0.0) }?.1 ?? "CLI 背景服務"
            if !isRunning {
                return ("Homebrew · \(svc)（\(desc)）", .safeToRemove,
                        "由 Homebrew 註冊的「\(svc)」背景啟動檔，目前「未在背景執行」。",
                        "可以安心移除！只會刪開機啟動檔，不影響套件本身；日後執行 `brew services start \(svc)` 即可恢復。")
            }
            return ("Homebrew · \(svc)（\(desc)）", .removableIfUnused,
                    "由 Homebrew 啟動的「\(svc)」開發服務，目前「正在背景執行中」。",
                    "若正在開發使用 \(svc) 請保留；暫時不用可點「暫停」或移除（日後 `brew services start \(svc)` 可恢復）。")
        case .installedApp, .unmatchedBackground:
            if lower.hasPrefix("com.google.keystone.") {
                return ("Google 舊版更新工具 (Keystone)", .removableIfUnused, "Google Chrome 舊版背景更新架構。", "移除不影響開啟 Chrome。")
            }
            if lower.hasPrefix("com.google.googleupdater") {
                return ("Google 軟體自動更新 (GoogleUpdater)", .keepRecommended, "負責在背景自動更新 Google Chrome 安全修補。", "建議保留以維持安全更新。")
            }
            if lower.contains("watchman") {
                return ("Watchman 檔案變動監控服務", isRunning ? .removableIfUnused : .safeToRemove,
                        "Meta 開發的檔案監控工具（常見於 React Native / Metro）。",
                        isRunning ? "目前正在執行，沒在開發可暫停或移除。" : "目前未執行，移除後開發時會自動按需啟動。")
            }
            if lower.hasPrefix("org.openvpn.") {
                let app = matchedAppName ?? "OpenVPN Connect"
                return ("\(app) 背景連線服務", .keepRecommended, "屬於已安裝的「\(app)」，負責建立系統 VPN 網路通道。", "仍需 VPN 請保留；不用可至「刪除軟體」一併移除。")
            }
            if lower.hasPrefix("com.docker.") {
                return ("Docker Desktop 系統服務", .keepRecommended, "屬於「Docker Desktop」，負責容器網路與本機 Socket。", "使用 Docker 時必備，建議保留。")
            }
            if status == .installedApp, let app = matchedAppName {
                return ("\(app) 背景服務", .keepRecommended, "對應已安裝的「\(app)」，用於自動更新或常駐功能。", "建議保留；若不需此軟體請至「刪除軟體」一併移除。")
            }
            let bin = executablePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? label
            return ("\(bin)（獨立背景服務）", .removableIfUnused,
                    "找不到對應的桌面應用程式，屬於獨立背景工具或舊軟體服務檔。",
                    "請確認目標路徑是否為常用工具；確定沒在用可安全移至垃圾桶。")
        }
    }

    public static func buildInstalledAppCatalog() -> InstalledAppCatalog {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                     URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Applications/Utilities")]
        var bidMap: [String: String] = [:], nameMap: [String: String] = [:], paths: Set<String> = []

        func register(_ url: URL) {
            let resolved = url.resolvingSymlinksInPath()
            paths.insert(url.standardizedFileURL.path); paths.insert(resolved.standardizedFileURL.path)
            let plist = NSDictionary(contentsOf: resolved.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
            let display = (plist?["CFBundleDisplayName"] as? String) ?? (plist?["CFBundleName"] as? String) ?? resolved.deletingPathExtension().lastPathComponent
            if let bid = (plist?["CFBundleIdentifier"] as? String)?.lowercased(), !bid.isEmpty { bidMap[bid] = display }
            nameMap[display.lowercased()] = display
            nameMap[resolved.deletingPathExtension().lastPathComponent.lowercased()] = display
        }

        for root in roots where fm.fileExists(atPath: root.path) {
            for item in DiskScanner.immediateChildren(at: root) {
                if item.pathExtension == "app" { register(item) }
                else if let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]), v.isDirectory == true, v.isPackage != true {
                    for sub in DiskScanner.immediateChildren(at: item) where sub.pathExtension == "app" { register(sub) }
                }
            }
        }
        return InstalledAppCatalog(bundleIDToName: bidMap, appNameToDisplay: nameMap, appBundlePaths: paths)
    }

    private static func queryRunningLaunchctlServices() -> [String: Int] {
        let res = ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: ["list"]))
        var running: [String: Int] = [:]
        for line in res.stdout.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            if cols.count >= 3, let pid = Int(cols[0]) { running[String(cols[2])] = pid }
        }
        return running
    }

    public func scanStaleBTMItems() async -> [StaleBTMItem] {
        await Task.detached(priority: .userInitiated) {
            let res = ShellRunner.run(CommandSpec(executable: "/usr/bin/sfltool", arguments: ["dumpbtm"]))
            return Self.parseStaleBTMOutput(res.stdout, currentUID: Int(getuid()),
                                            homePath: FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path)
        }.value
    }

    public static func parseStaleBTMOutput(_ output: String, currentUID: Int, homePath: String) -> [StaleBTMItem] {
        let fm = FileManager.default
        var inSection = false, name: String?, type: String?, url: String?, bid: String?
        var results: [StaleBTMItem] = [], seen: Set<String> = []

        func flush() {
            defer { name = nil; type = nil; url = nil; bid = nil }
            guard inSection, let rawURL = url, rawURL.hasPrefix("/") else { return }
            let resolvedName = name ?? URL(fileURLWithPath: rawURL).deletingPathExtension().lastPathComponent
            guard !resolvedName.isEmpty, resolvedName != "(null)", !(bid?.lowercased().hasPrefix("com.apple.") ?? false) else { return }
            let uidPrefix = "/Users/\(currentUID)/"
            let resolvedPath = rawURL.hasPrefix(uidPrefix) ? homePath + "/" + rawURL.dropFirst(uidPrefix.count) : rawURL
            let reason: StaleBTMReason? = resolvedPath.contains("/.Trash/") ? .appInTrash : (!fm.fileExists(atPath: resolvedPath) ? .appDeleted : nil)
            guard let staleReason = reason, seen.insert("\(resolvedName)|\(resolvedPath)").inserted else { return }
            results.append(StaleBTMItem(name: resolvedName, bundleIdentifier: bid, urlPath: resolvedPath, itemType: type ?? "app", reason: staleReason))
        }

        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Records for UID ") {
                flush()
                inSection = t.hasPrefix("Records for UID \(currentUID) ") || t.hasPrefix("Records for UID -2 ")
            } else if inSection {
                if t.hasPrefix("#") && t.hasSuffix(":") { flush() }
                else if t.hasPrefix("Name:") { let v = t.dropFirst(5).trimmingCharacters(in: .whitespaces); if v != "(null)" { name = v } }
                else if t.hasPrefix("Type:") { type = t.dropFirst(5).trimmingCharacters(in: .whitespaces).components(separatedBy: " (").first }
                else if t.hasPrefix("URL:") { let v = t.dropFirst(4).trimmingCharacters(in: .whitespaces); if v != "(null)" { url = v } }
                else if t.hasPrefix("Bundle Identifier:") { let v = t.dropFirst(18).trimmingCharacters(in: .whitespaces); if v != "(null)" { bid = v } }
            }
        }
        flush()
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
