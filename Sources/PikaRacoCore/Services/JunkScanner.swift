import Foundation

/// Unified, parallel, data-driven scanner replacing both SystemJunkScanner and DeveloperJunkScanner.
public struct JunkScanner: Sendable {
    public init() {}

    private struct TargetSpec {
        let name: String
        let relPath: String
        let category: JunkCategory
        let safety: CleanSafetyLevel
        let detail: String
        let expandChildren: Bool
        let minSize: Int64
        let defaultSelected: Bool
        let isReadOnlyHint: Bool

        init(
            _ name: String, _ relPath: String, _ category: JunkCategory,
            safety: CleanSafetyLevel = .safe, detail: String = "",
            expand: Bool = false, minSize: Int64 = 100 * 1024,
            selected: Bool = true, readOnly: Bool = false
        ) {
            self.name = name; self.relPath = relPath; self.category = category
            self.safety = safety; self.detail = detail; self.expandChildren = expand
            self.minSize = minSize; self.defaultSelected = selected; self.isReadOnlyHint = readOnly
        }
    }

    public func scanSystemJunk() async -> [CleanItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            let browserSpecs: [(String, String)] = [
                ("Google Chrome 快取", "Library/Caches/Google/Chrome"),
                ("Microsoft Edge 快取", "Library/Caches/Microsoft Edge"),
                ("Brave 瀏覽器快取", "Library/Caches/BraveSoftware"),
                ("Firefox 快取", "Library/Caches/Firefox"),
                ("Arc 瀏覽器快取", "Library/Caches/company.thebrowser.Browser"),
                ("Opera 快取", "Library/Caches/com.operasoftware.Opera")
            ]

            var candidates: [(name: String, url: URL, category: JunkCategory, safety: CleanSafetyLevel, detail: String, minSize: Int64, selected: Bool, readOnly: Bool)] = []
            var seen: Set<String> = []

            for (name, rel) in browserSpecs {
                let u = home.appendingPathComponent(rel)
                guard fm.fileExists(atPath: u.path) else { continue }
                seen.insert(u.standardizedFileURL.path)
                candidates.append((name, u, .browserCaches, .safe, u.path, 1024, true, false))
            }

            let excludedCaches: Set<String> = [
                "com.apple.bird", "CloudKit", "com.apple.iCloudHelper", "Homebrew", "pip", "Yarn",
                "CocoaPods", "org.swift.swiftpm", "go-build", "pypoetry",
                "Google", "BraveSoftware", "Firefox", "Microsoft Edge", "company.thebrowser.Browser"
            ]
            for child in DiskScanner.immediateChildren(at: home.appendingPathComponent("Library/Caches")) {
                let name = child.lastPathComponent
                let path = child.standardizedFileURL.path
                if name.hasPrefix(".") || seen.contains(path) || excludedCaches.contains(where: { name == $0 || name.hasPrefix($0) }) { continue }
                seen.insert(path)
                candidates.append((name, child, .userCaches, .safe, "應用程式快取", 64 * 1024, true, false))
            }

            for child in DiskScanner.immediateChildren(at: home.appendingPathComponent("Library/Logs")) {
                let name = child.lastPathComponent
                if name == "DiagnosticReports" || name.hasPrefix(".") { continue }
                candidates.append((name, child, .appLogs, .safe, "應用程式執行日誌", 16 * 1024, true, false))
            }

            for child in DiskScanner.immediateChildren(at: home.appendingPathComponent("Library/Logs/DiagnosticReports")) {
                candidates.append((child.lastPathComponent, child, .crashReports, .safe, "系統與應用程式當機報告", 1, true, false))
            }

            for child in DiskScanner.immediateChildren(at: home.appendingPathComponent("Library/Saved Application State")) {
                let cleanName = child.lastPathComponent.replacingOccurrences(of: ".savedState", with: "")
                candidates.append((cleanName, child, .savedState, .moderate, "應用程式視窗還原狀態", 32 * 1024, false, false))
            }

            let mailDir = home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
            if fm.fileExists(atPath: mailDir.path) {
                for child in DiskScanner.immediateChildren(at: mailDir) {
                    candidates.append((child.lastPathComponent, child, .mailAttachments, .moderate, "Apple Mail 下載的本機附件副本", 1, false, false))
                }
            }

            let trashURL = home.appendingPathComponent(".Trash")
            if fm.isReadableFile(atPath: trashURL.path) {
                candidates.append(("目前垃圾桶內的檔案", trashURL, .trash, .caution, "檔案已在垃圾桶中，可在 Finder 或選單列手動清空", 1, false, true))
            }

            let sizes = DiskScanner.parallelSizes(for: candidates.map(\.url))
            return zip(candidates, sizes).compactMap { c, size in
                guard size >= c.minSize else { return nil }
                return CleanItem(name: c.name, url: c.url, size: size, category: c.category,
                                 safety: c.safety, detail: c.detail, isReadOnlyHint: c.readOnly, isSelected: c.selected)
            }.sorted { $0.size > $1.size }
        }.value
    }

    public func scanDeveloperJunk() async -> [CleanItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            let specs: [TargetSpec] = [
                TargetSpec("Xcode DerivedData", "Library/Developer/Xcode/DerivedData", .xcodeDerivedData, detail: "Xcode 專案編譯索引與中間產物，清除後會自動重建", expand: true),
                TargetSpec("Xcode Archives", "Library/Developer/Xcode/Archives", .xcodeArchives, safety: .caution, detail: "舊版 App 封存與 dSYM 符號檔（建議確認不再需要後再清理）", expand: true, selected: false),
                TargetSpec("iOS DeviceSupport", "Library/Developer/Xcode/iOS DeviceSupport", .xcodeArchives, safety: .moderate, detail: "連接真機除錯時下載的 iOS 符號檔", expand: true, selected: false),
                TargetSpec("CoreSimulator 快取", "Library/Developer/CoreSimulator/Caches", .simulatorCaches, detail: "iOS 模擬器暫存快取", expand: true),
                TargetSpec("Homebrew 下載快取", "Library/Caches/Homebrew", .homebrew, detail: "brew 安裝軟體時留存的壓縮套件"),
                TargetSpec("npm 快取 (~/.npm)", ".npm", .nodeJS, detail: "npm 套件下載快取"),
                TargetSpec("Yarn 快取", "Library/Caches/Yarn", .nodeJS, detail: "Yarn 套件快取"),
                TargetSpec("pnpm Store", "Library/pnpm/store", .nodeJS, safety: .moderate, detail: "pnpm 全域套件儲存庫（清理後專案需重新 pnpm install）", selected: false),
                TargetSpec("Bun 套件快取", ".bun/install/cache", .nodeJS, detail: "Bun 安裝快取"),
                TargetSpec("pip 快取", "Library/Caches/pip", .python, detail: "Python pip wheel 與下載快取"),
                TargetSpec("uv 快取", ".cache/uv", .python, detail: "Python uv 套件快取"),
                TargetSpec("Poetry 快取", "Library/Caches/pypoetry", .python, detail: "Python Poetry 快取"),
                TargetSpec("CocoaPods 快取", "Library/Caches/CocoaPods", .cocoaPodsAndSPM, detail: "CocoaPods 套件快取"),
                TargetSpec("SwiftPM 快取", "Library/Caches/org.swift.swiftpm", .cocoaPodsAndSPM, detail: "Swift Package Manager 套件快取"),
                TargetSpec("Cargo 套件快取", ".cargo/registry/cache", .rustAndGo, detail: "Rust Cargo 下載的 crate 壓縮檔"),
                TargetSpec("Go Build 快取", "Library/Caches/go-build", .rustAndGo, detail: "Go 語言編譯快取"),
                TargetSpec("Gradle 快取", ".gradle/caches", .rustAndGo, safety: .moderate, detail: "Gradle 編譯與依賴快取", selected: false),
                TargetSpec("Docker Desktop 磁碟映像 (Docker.raw)", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", .dockerInfo, safety: .caution, detail: "為避免遺失容器與 Volume，請在終端機執行 `docker system prune -a` 釋放空間", selected: false, readOnly: true)
            ]

            var candidates: [(name: String, url: URL, spec: TargetSpec)] = []
            for spec in specs {
                let url = home.appendingPathComponent(spec.relPath)
                guard fm.fileExists(atPath: url.path) else { continue }
                if spec.expandChildren {
                    for child in DiskScanner.immediateChildren(at: url) where !child.lastPathComponent.hasPrefix(".") {
                        candidates.append(("\(spec.name): \(child.lastPathComponent)", child, spec))
                    }
                } else {
                    candidates.append((spec.name, url, spec))
                }
            }

            let sizes = DiskScanner.parallelSizes(for: candidates.map(\.url))
            return zip(candidates, sizes).compactMap { c, size in
                guard size >= c.spec.minSize else { return nil }
                return CleanItem(name: c.name, url: c.url, size: size, category: c.spec.category,
                                 safety: c.spec.safety, detail: c.spec.detail,
                                 isReadOnlyHint: c.spec.isReadOnlyHint, isSelected: c.spec.defaultSelected)
            }.sorted { $0.size > $1.size }
        }.value
    }
}

public struct SystemJunkScanner: Sendable {
    public init() {}
    public func scan() async -> [CleanItem] { await JunkScanner().scanSystemJunk() }
}

public struct DeveloperJunkScanner: Sendable {
    public init() {}
    public func scan() async -> [CleanItem] { await JunkScanner().scanDeveloperJunk() }
}
