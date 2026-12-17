import Foundation

public struct JunkScanner: Sendable {
    public init() {}
    private struct Spec {
        let name, relPath: String; let category: JunkCategory; let safety: CleanSafetyLevel; let detail: String
        let expand: Bool; let minSize: Int64; let selected, readOnly: Bool; let strip: String?; let exclude: Set<String>
        init(_ n: String, _ p: String, _ c: JunkCategory, s: CleanSafetyLevel = .safe, d: String = "", ex: Bool = false, min: Int64 = 100 * 1024, sel: Bool = true, ro: Bool = false, strip: String? = nil, skip: Set<String> = []) {
            name = n; relPath = p; category = c; safety = s; detail = d; expand = ex; minSize = min; selected = sel; readOnly = ro; self.strip = strip; exclude = skip
        }
    }
    private static let excludedCaches: Set<String> = ["com.apple.bird", "CloudKit", "com.apple.iCloudHelper", "Homebrew", "pip", "Yarn", "CocoaPods", "org.swift.swiftpm", "go-build", "pypoetry", "Google", "BraveSoftware", "Firefox", "Microsoft Edge", "company.thebrowser.Browser"]

    public func scanSystemJunk() async -> [CleanItem] {
        await scanSpecs([
            Spec("Google Chrome 快取", "Library/Caches/Google/Chrome", .browserCaches, min: 1024), Spec("Microsoft Edge 快取", "Library/Caches/Microsoft Edge", .browserCaches, min: 1024),
            Spec("Brave 瀏覽器快取", "Library/Caches/BraveSoftware", .browserCaches, min: 1024), Spec("Firefox 快取", "Library/Caches/Firefox", .browserCaches, min: 1024),
            Spec("Arc 瀏覽器快取", "Library/Caches/company.thebrowser.Browser", .browserCaches, min: 1024), Spec("Opera 快取", "Library/Caches/com.operasoftware.Opera", .browserCaches, min: 1024),
            Spec("", "Library/Caches", .userCaches, d: "應用程式快取", ex: true, min: 64 * 1024, skip: Self.excludedCaches),
            Spec("", "Library/Logs", .appLogs, d: "應用程式執行日誌", ex: true, min: 16 * 1024, skip: ["DiagnosticReports"]),
            Spec("", "Library/Logs/DiagnosticReports", .crashReports, d: "系統與應用程式當機報告", ex: true, min: 1),
            Spec("", "Library/Saved Application State", .savedState, s: .moderate, d: "應用程式視窗還原狀態", ex: true, min: 32 * 1024, sel: false, strip: ".savedState"),
            Spec("", "Library/Containers/com.apple.mail/Data/Library/Mail Downloads", .mailAttachments, s: .moderate, d: "Apple Mail 下載的本機附件副本", ex: true, min: 1, sel: false),
            Spec("目前垃圾桶內的檔案", ".Trash", .trash, s: .caution, d: "檔案已在垃圾桶中，可在 Finder 或選單列手動清空", min: 1, sel: false, ro: true)
        ])
    }

    public func scanDeveloperJunk() async -> [CleanItem] {
        await scanSpecs([
            Spec("Xcode DerivedData", "Library/Developer/Xcode/DerivedData", .xcodeDerivedData, d: "Xcode 專案編譯索引與中間產物，清除後會自動重建", ex: true),
            Spec("Xcode Archives", "Library/Developer/Xcode/Archives", .xcodeArchives, s: .caution, d: "舊版 App 封存與 dSYM 符號檔（建議確認不再需要後再清理）", ex: true, sel: false),
            Spec("iOS DeviceSupport", "Library/Developer/Xcode/iOS DeviceSupport", .xcodeArchives, s: .moderate, d: "連接實體裝置除錯時下載的 iOS 符號檔", ex: true, sel: false),
            Spec("CoreSimulator 快取", "Library/Developer/CoreSimulator/Caches", .simulatorCaches, d: "iOS 模擬器暫存快取", ex: true),
            Spec("Homebrew 下載快取", "Library/Caches/Homebrew", .homebrew, d: "brew 安裝軟體時留存的壓縮套件"), Spec("npm 快取 (~/.npm)", ".npm", .nodeJS, d: "npm 套件下載快取"),
            Spec("Yarn 快取", "Library/Caches/Yarn", .nodeJS, d: "Yarn 套件快取"), Spec("pnpm Store", "Library/pnpm/store", .nodeJS, s: .moderate, d: "pnpm 全域套件儲存庫（清理後專案需重新 pnpm install）", sel: false),
            Spec("Bun 套件快取", ".bun/install/cache", .nodeJS, d: "Bun 安裝快取"), Spec("pip 快取", "Library/Caches/pip", .python, d: "Python pip wheel 與下載快取"),
            Spec("uv 快取", ".cache/uv", .python, d: "Python uv 套件快取"), Spec("Poetry 快取", "Library/Caches/pypoetry", .python, d: "Python Poetry 快取"),
            Spec("CocoaPods 快取", "Library/Caches/CocoaPods", .cocoaPodsAndSPM, d: "CocoaPods 套件快取"), Spec("SwiftPM 快取", "Library/Caches/org.swift.swiftpm", .cocoaPodsAndSPM, d: "Swift Package Manager 套件快取"),
            Spec("Cargo 套件快取", ".cargo/registry/cache", .rustAndGo, d: "Rust Cargo 下載的 crate 壓縮檔"), Spec("Go Build 快取", "Library/Caches/go-build", .rustAndGo, d: "Go 語言編譯快取"),
            Spec("Gradle 快取", ".gradle/caches", .rustAndGo, s: .moderate, d: "Gradle 編譯與相依套件快取", sel: false),
            Spec("Docker Desktop 磁碟映像 (Docker.raw)", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", .dockerInfo, s: .caution, d: "為避免遺失容器與 Volume，請在終端機執行 `docker system prune -a` 釋放空間", sel: false, ro: true)
        ])
    }

    private func scanSpecs(_ specs: [Spec]) async -> [CleanItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
            var cand: [(name: String, url: URL, spec: Spec)] = [], seen: Set<String> = []
            for s in specs {
                let u = home.appendingPathComponent(s.relPath)
                guard s.readOnly ? fm.isReadableFile(atPath: u.path) : fm.fileExists(atPath: u.path) else { continue }
                if s.expand {
                    for c in DiskScanner.immediateChildren(at: u) {
                        let raw = c.lastPathComponent, p = c.standardizedFileURL.path
                        if raw.hasPrefix(".") || !seen.insert(p).inserted || s.exclude.contains(where: { raw == $0 || raw.hasPrefix($0) }) { continue }
                        let clean = s.strip.map { raw.replacingOccurrences(of: $0, with: "") } ?? raw
                        cand.append((s.name.isEmpty ? clean : "\(s.name): \(clean)", c, s))
                    }
                } else if seen.insert(u.standardizedFileURL.path).inserted { cand.append((s.name, u, s)) }
            }
            return zip(cand, DiskScanner.parallelSizes(for: cand.map(\.url))).compactMap { c, sz in
                sz >= c.spec.minSize ? CleanItem(name: c.name, url: c.url, size: sz, category: c.spec.category, safety: c.spec.safety, detail: c.spec.detail.isEmpty ? c.url.path : c.spec.detail, isReadOnlyHint: c.spec.readOnly, isSelected: c.spec.selected) : nil
            }.sorted { $0.size > $1.size }
        }.value
    }
}
