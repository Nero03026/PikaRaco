import Darwin
import Foundation

public struct InstalledAppCatalog: Sendable {
    public let bundleIDToName, appNameToDisplay: [String: String]; public let appBundlePaths: Set<String>
    public init(bundleIDToName: [String: String], appNameToDisplay: [String: String], appBundlePaths: Set<String>) {
        self.bundleIDToName = bundleIDToName; self.appNameToDisplay = appNameToDisplay; self.appBundlePaths = appBundlePaths
    }
    public func matchApp(forBundleIDOrLabel identifier: String, executablePath: String? = nil) -> String? {
        let low = identifier.lowercased(), exec = executablePath?.lowercased() ?? ""
        if let exact = bundleIDToName[low] { return exact }
        if let hit = bundleIDToName.first(where: { low.hasPrefix($0.key + ".") || $0.key.hasPrefix(low + ".") }) { return hit.value }
        if !exec.isEmpty {
            for (n, d) in appNameToDisplay where n.count >= 5 {
                let c = n.replacingOccurrences(of: " ", with: "")
                if exec.contains("/\(c).") || exec.contains("/\(c)/") || exec.contains("/\(n).") || exec.contains("/\(n)/") { return d }
            }
        }
        let parts = low.split(separator: ".").map(String.init)
        let broad: Set<String> = ["google", "microsoft", "adobe", "apple", "meta", "amazon", "jetbrains", "github"]
        if parts.count >= 2, parts[1].count >= 4, !broad.contains(parts[1]) {
            let v = parts[1]
            if let hit = bundleIDToName.first(where: { let p = $0.key.split(separator: "."); return p.count >= 2 && p[0] == parts[0] && p[1] == v }) { return hit.value }
            if v.count >= 6 {
                for (n, d) in appNameToDisplay { if (n.split(separator: " ").first.map(String.init) ?? n) == v || n.replacingOccurrences(of: " ", with: "") == v { return d } }
            }
        }
        for (n, d) in appNameToDisplay where n.count >= 5 {
            let c = n.replacingOccurrences(of: " ", with: "")
            if low.contains(".\(c).") || low.hasSuffix(".\(c)") || low == c { return d }
        }
        return nil
    }
}

public struct BackgroundItemsScanner: Sendable {
    public init() {}

    public func scan(statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]) async -> [BackgroundLoginItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser, catalog = Self.buildInstalledAppCatalog(), running = Self.queryRunningLaunchctlServices()
            let locations: [(BackgroundItemScope, URL, Bool)] = [
                (.userLaunchAgent, home.appendingPathComponent("Library/LaunchAgents"), true), (.globalLaunchAgent, URL(fileURLWithPath: "/Library/LaunchAgents"), true),
                (.globalLaunchDaemon, URL(fileURLWithPath: "/Library/LaunchDaemons"), true), (.privilegedHelper, URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), false)
            ]
            var items: [BackgroundLoginItem] = []
            for (scope, dir, isPlist) in locations where fm.fileExists(atPath: dir.path) {
                for child in DiskScanner.immediateChildren(at: dir) where !child.lastPathComponent.hasPrefix(".") {
                    if isPlist {
                        if child.pathExtension.lowercased() == "plist", let p = Self.parseLaunchPlist(at: child, scope: scope, catalog: catalog, runningServices: running, statsByPID: statsByPID) { items.append(p) }
                    } else {
                        let name = child.lastPathComponent; guard !name.lowercased().hasPrefix("com.apple.") else { continue }
                        let matched = catalog.matchApp(forBundleIDOrLabel: name, executablePath: child.path)
                        let status: BackgroundItemStatus = matched != nil ? .installedApp : .unmatchedBackground
                        let pid = running[name], st = pid.flatMap { statsByPID[Int32($0)] }
                        let adv = Self.generateAdvice(label: name, executablePath: child.path, status: status, matchedAppName: matched, isRunning: pid != nil)
                        items.append(BackgroundLoginItem(label: name, friendlyName: adv.friendly, systemSettingsName: name, plistURL: child, executablePath: child.path, executableExists: true, scope: scope, status: status, recommendation: adv.rec, explanation: adv.exp, impactNote: adv.impact, matchedAppName: matched, isRunning: pid != nil, pid: pid, memoryBytes: st?.memoryBytes ?? 0, cpuPercent: st?.cpu ?? 0, fileSize: DiskScanner.itemSizeSync(at: child)))
                    }
                }
            }
            let rank: [RemovalRecommendation: Int] = [.safeToRemove: 0, .removableIfUnused: 1, .keepRecommended: 2]
            return items.sorted { (rank[$0.recommendation] ?? 9, $0.label.lowercased()) < (rank[$1.recommendation] ?? 9, $1.label.lowercased()) }
        }.value
    }

    public static func extractReferencedAppPath(from path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let low = path.lowercased()
        if let r = low.range(of: ".app/") { return String(path[..<path.index(r.upperBound, offsetBy: -1)]) }
        return low.hasSuffix(".app") ? path : nil
    }

    public static func parseLaunchPlist(at url: URL, scope: BackgroundItemScope, catalog: InstalledAppCatalog, runningServices: [String: Int], statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]) -> BackgroundLoginItem? {
        guard let dict = NSDictionary(contentsOf: url) as? [String: Any] else { return nil }
        let label = (dict["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
        guard !label.lowercased().hasPrefix("com.apple.") else { return nil }
        let program = dict["Program"] as? String, args = (dict["ProgramArguments"] as? [String]) ?? [], bundleProg = dict["BundleProgram"] as? String
        let assocIDs = (dict["AssociatedBundleIdentifiers"] as? [String]) ?? (dict["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        let exec = (program ?? args.first ?? bundleProg).map { ($0 as NSString).expandingTildeInPath }
        let refApp = ([program, bundleProg].compactMap { $0 } + args).compactMap { extractReferencedAppPath(from: ($0 as NSString).expandingTildeInPath) }.first
        let exists = exec.map { !$0.hasPrefix("/") || FileManager.default.fileExists(atPath: $0) } ?? true
        let (status, matched) = classifyItem(label: label, executablePath: exec, executableExists: exists, referencedAppPath: refApp, associatedBundleIDs: assocIDs, catalog: catalog)
        let pid = runningServices[label], st = pid.flatMap { statsByPID[Int32($0)] }
        let adv = generateAdvice(label: label, executablePath: exec, status: status, matchedAppName: matched, isRunning: pid != nil)
        return BackgroundLoginItem(label: label, friendlyName: adv.friendly, systemSettingsName: exec.map { URL(fileURLWithPath: $0).lastPathComponent }, plistURL: url, executablePath: exec, executableExists: exists, associatedBundleIDs: assocIDs, scope: scope, status: status, recommendation: adv.rec, explanation: adv.exp, impactNote: adv.impact, matchedAppName: matched, isRunning: pid != nil, pid: pid, memoryBytes: st?.memoryBytes ?? 0, cpuPercent: st?.cpu ?? 0, runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false, fileSize: DiskScanner.itemSizeSync(at: url), isSelected: status.isConfirmedOrphan)
    }

    public static func classifyItem(label: String, executablePath: String?, executableExists: Bool, referencedAppPath: String?, associatedBundleIDs: [String], catalog: InstalledAppCatalog) -> (BackgroundItemStatus, String?) {
        let low = label.lowercased(), exec = executablePath?.lowercased() ?? ""
        if let appPath = referencedAppPath {
            let std = URL(fileURLWithPath: appPath).standardizedFileURL.path
            return (catalog.appBundlePaths.contains(std) || FileManager.default.fileExists(atPath: std)) ? (.installedApp, URL(fileURLWithPath: std).deletingPathExtension().lastPathComponent) : (.orphanedAppRemoved, nil)
        }
        if let e = executablePath, e.hasPrefix("/"), !executableExists { return (.orphanedMissingExecutable, nil) }
        if low.hasPrefix("homebrew.mxcl.") || exec.hasPrefix("/opt/homebrew/") || exec.hasPrefix("/usr/local/opt/") { return (.homebrewService, nil) }
        if !associatedBundleIDs.isEmpty {
            for bid in associatedBundleIDs { if let m = catalog.matchApp(forBundleIDOrLabel: bid, executablePath: executablePath) { return (.installedApp, m) } }
            return (.orphanedAppRemoved, nil)
        }
        if let m = catalog.matchApp(forBundleIDOrLabel: label, executablePath: executablePath) { return (.installedApp, m) }
        if (low.hasPrefix("com.google.googleupdater") || low.hasPrefix("com.google.keystone")), catalog.bundleIDToName["com.google.chrome"] != nil { return (.installedApp, "Google Chrome") }
        return (.unmatchedBackground, nil)
    }

    private static func generateAdvice(label: String, executablePath: String?, status: BackgroundItemStatus, matchedAppName: String?, isRunning: Bool) -> (friendly: String, rec: RemovalRecommendation, exp: String, impact: String) {
        let low = label.lowercased()
        switch status {
        case .orphanedAppRemoved: return ("\(label)（已刪除軟體殘留）", .safeToRemove, "此背景服務指向的應用程式已經從電腦移除，只剩下空的開機設定檔。", "移除完全安全、無任何副作用，可讓系統「登入項目」清單更乾淨。")
        case .orphanedMissingExecutable: return ("\(label)（遺失執行檔）", .safeToRemove, "設定檔指定的執行程式已不存在於磁碟中，開機時只會嘗試啟動失敗。", "移除完全安全，可避免系統背景重複嘗試啟動無效服務。")
        case .homebrewService:
            let svc = low.hasPrefix("homebrew.mxcl.") ? String(label.dropFirst(14)) : label
            let desc = [("php", "PHP-FPM 網頁後端"), ("mysql", "MySQL 資料庫"), ("mariadb", "MariaDB 資料庫"), ("postgres", "PostgreSQL 資料庫"), ("redis", "Redis 快取"), ("httpd", "Apache 伺服器"), ("nginx", "Nginx 伺服器"), ("dnsmasq", "本機 DNS 代理"), ("mongo", "MongoDB 資料庫")].first { svc.lowercased().hasPrefix($0.0) }?.1 ?? "CLI 背景服務"
            return isRunning ? ("Homebrew · \(svc)（\(desc)）", .removableIfUnused, "由 Homebrew 啟動的「\(svc)」開發服務，目前「正在背景執行中」。", "若正在開發使用 \(svc) 請保留；暫時不用可點「暫停」或移除（日後 `brew services start \(svc)` 可恢復）。") : ("Homebrew · \(svc)（\(desc)）", .safeToRemove, "由 Homebrew 註冊的「\(svc)」背景啟動檔，目前「未在背景執行」。", "可以安心移除！只會刪開機啟動檔，不影響套件本身；日後執行 `brew services start \(svc)` 即可恢復。")
        case .installedApp, .unmatchedBackground:
            if low.hasPrefix("com.google.keystone.") { return ("Google 舊版更新工具 (Keystone)", .removableIfUnused, "Google Chrome 舊版背景更新架構。", "移除不影響開啟 Chrome。") }
            if low.hasPrefix("com.google.googleupdater") { return ("Google 軟體自動更新 (GoogleUpdater)", .keepRecommended, "負責在背景自動更新 Google Chrome 安全修補。", "建議保留以維持安全更新。") }
            if low.contains("watchman") { return ("Watchman 檔案變動監控服務", isRunning ? .removableIfUnused : .safeToRemove, "Meta 開發的檔案監控工具（常見於 React Native / Metro）。", isRunning ? "目前正在執行，沒在開發可暫停或移除。" : "目前未執行，移除後開發時會自動按需啟動。") }
            if low.hasPrefix("org.openvpn.") { let a = matchedAppName ?? "OpenVPN Connect"; return ("\(a) 背景連線服務", .keepRecommended, "屬於已安裝的「\(a)」，負責建立系統 VPN 網路通道。", "仍需 VPN 請保留；不用可至「解除安裝軟體」一併移除。") }
            if low.hasPrefix("com.docker.") { return ("Docker Desktop 系統服務", .keepRecommended, "屬於「Docker Desktop」，負責容器網路與本機 Socket。", "使用 Docker 時必備，建議保留。") }
            if status == .installedApp, let a = matchedAppName { return ("\(a) 背景服務", .keepRecommended, "對應已安裝的「\(a)」，用於自動更新或常駐功能。", "建議保留；若不需此軟體請至「解除安裝軟體」一併移除。") }
            return ("\(executablePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? label)（獨立背景服務）", .removableIfUnused, "找不到對應的桌面應用程式，屬於獨立背景工具或舊軟體服務檔。", "請確認目標路徑是否為常用工具；確定沒在用可安全移至垃圾桶。")
        }
    }

    public static func buildInstalledAppCatalog() -> InstalledAppCatalog {
        let h = FileManager.default.homeDirectoryForCurrentUser; var bidMap: [String: String] = [:], nameMap: [String: String] = [:], paths: Set<String> = []
        for url in DiskScanner.discoverApps(in: [URL(fileURLWithPath: "/Applications"), h.appendingPathComponent("Applications"), URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Applications/Utilities")]) {
            let res = url.resolvingSymlinksInPath(); paths.insert(url.standardizedFileURL.path); paths.insert(res.standardizedFileURL.path)
            let p = NSDictionary(contentsOf: res.appendingPathComponent("Contents/Info.plist")) as? [String: Any], d = (p?["CFBundleDisplayName"] as? String) ?? (p?["CFBundleName"] as? String) ?? res.deletingPathExtension().lastPathComponent
            if let bid = (p?["CFBundleIdentifier"] as? String)?.lowercased(), !bid.isEmpty { bidMap[bid] = d }
            nameMap[d.lowercased()] = d; nameMap[res.deletingPathExtension().lastPathComponent.lowercased()] = d
        }
        return InstalledAppCatalog(bundleIDToName: bidMap, appNameToDisplay: nameMap, appBundlePaths: paths)
    }

    private static func queryRunningLaunchctlServices() -> [String: Int] {
        var r: [String: Int] = [:]
        for line in ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: ["list"])).stdout.split(separator: "\n").dropFirst() {
            let c = line.split(separator: "\t", omittingEmptySubsequences: false); if c.count >= 3, let pid = Int(c[0]) { r[String(c[2])] = pid }
        }
        return r
    }

    public func scanStaleBTMItems() async -> [StaleBTMItem] {
        await Task.detached(priority: .userInitiated) { Self.parseStaleBTMOutput(ShellRunner.run(CommandSpec(executable: "/usr/bin/sfltool", arguments: ["dumpbtm"])).stdout, currentUID: Int(getuid()), homePath: FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path) }.value
    }

    public static func parseStaleBTMOutput(_ output: String, currentUID: Int, homePath: String) -> [StaleBTMItem] {
        let fm = FileManager.default, normHome = homePath.hasSuffix("/") && homePath.count > 1 ? String(homePath.dropLast()) : homePath
        var inSec = false, name: String?, type: String?, url: String?, bid: String?, results: [StaleBTMItem] = [], seen: Set<String> = []
        func field(_ line: String, _ prefix: String) -> String? { guard line.hasPrefix(prefix) else { return nil }; let v = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces); return v == "(null)" ? nil : v }
        func flush() {
            defer { name = nil; type = nil; url = nil; bid = nil }
            guard inSec, var raw = url else { return }
            if raw.hasPrefix("file://"), let parsed = URL(string: raw)?.path { raw = parsed }
            guard raw.hasPrefix("/") else { return }
            while raw.count > 1 && raw.hasSuffix("/") { raw.removeLast() }
            let rName = name ?? URL(fileURLWithPath: raw).deletingPathExtension().lastPathComponent
            guard !rName.isEmpty, rName != "(null)", !(bid?.lowercased().hasPrefix("com.apple.") ?? false) else { return }
            let uidPrefix = "/Users/\(currentUID)/", path = raw.hasPrefix(uidPrefix) ? normHome + "/" + raw.dropFirst(uidPrefix.count) : raw
            let reason: StaleBTMReason? = path.lowercased().contains("/.trash/") ? .appInTrash : (!fm.fileExists(atPath: path) ? .appDeleted : nil)
            if let stale = reason, seen.insert("\(rName)|\(path)").inserted { results.append(StaleBTMItem(name: rName, bundleIdentifier: bid, urlPath: path, itemType: type ?? "app", reason: stale)) }
        }
        for line in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Records for UID ") { flush(); inSec = t.hasPrefix("Records for UID \(currentUID) ") || t.hasPrefix("Records for UID -2 ") }
            else if inSec {
                if t.hasPrefix("#") && t.hasSuffix(":") { flush() }
                else if let v = field(t, "Name:") { name = v } else if let v = field(t, "Type:") { type = v.components(separatedBy: " (").first }
                else if let v = field(t, "URL:") { url = v } else if let v = field(t, "Bundle Identifier:") { bid = v }
            }
        }
        flush(); return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
