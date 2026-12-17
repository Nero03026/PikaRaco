import AppKit
import Foundation
import os
import UniformTypeIdentifiers

public struct DefaultAppsService: Sendable {
    public init() {}
    public struct PresetSpec: Sendable { public let ext, description: String; public let group: FileTypeGroup }

    public static let presets: [PresetSpec] = ([
        ("txt", "純文字檔", .code), ("md", "Markdown 文件", .code), ("json", "JSON 資料檔", .code), ("yaml", "YAML 設定檔", .code),
        ("xml", "XML 標記檔", .code), ("csv", "CSV 表格資料", .code), ("log", "系統與程式日誌", .code), ("sh", "Shell 腳本", .code),
        ("py", "Python 程式碼", .code), ("js", "JavaScript 程式碼", .code), ("ts", "TypeScript 程式碼", .code), ("swift", "Swift 程式碼", .code),
        ("html", "HTML 網頁檔", .code), ("css", "CSS 樣式表", .code), ("sql", "SQL 資料庫腳本", .code),
        ("pdf", "PDF 文件", .documents), ("docx", "Word 文件", .documents), ("xlsx", "Excel 試算表", .documents),
        ("pptx", "PowerPoint 簡報", .documents), ("rtf", "RTF 格式文字", .documents), ("epub", "EPUB 電子書", .documents),
        ("mp4", "MP4 影片", .video), ("mov", "QuickTime 影片", .video), ("mkv", "MKV 高畫質影片", .video), ("avi", "AVI 影片", .video), ("webm", "WebM 網頁影片", .video),
        ("mp3", "MP3 音訊", .audio), ("wav", "WAV 無損音訊", .audio), ("flac", "FLAC 無損音樂", .audio), ("m4a", "M4A 音訊", .audio),
        ("png", "PNG 圖片", .images), ("jpg", "JPEG 圖片", .images), ("webp", "WebP 圖片", .images), ("gif", "GIF 動態圖", .images), ("heic", "Apple HEIC 照片", .images), ("svg", "SVG 向量圖", .images),
        ("zip", "ZIP 壓縮檔", .archives), ("rar", "RAR 壓縮檔", .archives), ("7z", "7-Zip 壓縮檔", .archives), ("tar", "TAR 封存檔", .archives), ("gz", "GZip 壓縮檔", .archives)
    ] as [(String, String, FileTypeGroup)]).map { PresetSpec(ext: $0.0, description: $0.1, group: $0.2) }

    private static let displayNameCache = OSAllocatedUnfairLock(initialState: [String: String]())

    public static func normalizeExtension(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.lowercased(); guard !s.isEmpty, s.count <= 24 else { return nil }
        var hasAlnum = false
        for b in s.utf8 {
            if (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) { hasAlnum = true }
            else if b != 0x2B && b != 0x2D && b != 0x5F { return nil }
        }
        return hasAlnum ? s : nil
    }

    public static func appDisplayName(for appURL: URL) -> String {
        let key = appURL.standardizedFileURL.path
        if let c = displayNameCache.withLock({ $0[key] }) { return c }
        let p = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        let name = [p?["CFBundleDisplayName"] as? String, p?["CFBundleName"] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? appURL.deletingPathExtension().lastPathComponent
        displayNameCache.withLock { $0[key] = name }; return name
    }

    public func inspectExtension(_ ext: String, description: String? = nil, group: FileTypeGroup = .custom) -> FileAssociationItem? {
        guard let norm = Self.normalizeExtension(ext), let ut = UTType(filenameExtension: norm) else { return nil }
        let ws = NSWorkspace.shared, def = ws.urlForApplication(toOpen: ut)?.standardizedFileURL
        var cand = ws.urlsForApplications(toOpen: ut).map(\.standardizedFileURL)
        if let d = def, !cand.contains(d) { cand.insert(d, at: 0) }
        var seen: Set<String> = []
        let uniq = cand.filter { seen.insert($0.path.lowercased()).inserted }.map { ($0, Self.appDisplayName(for: $0)) }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }.map(\.0)
        return FileAssociationItem(fileExtension: norm, utTypeIdentifier: ut.identifier, displayDescription: description ?? ut.localizedDescription ?? ".\(norm.uppercased()) 檔案", group: group, defaultAppURL: def, defaultAppName: def.map(Self.appDisplayName(for:)), candidateAppURLs: uniq)
    }

    public func scanAssociations(customExtensions: [String] = []) async -> [FileAssociationItem] {
        await Task.detached(priority: .userInitiated) {
            var seen: Set<String> = [], tasks: [(String, String?, FileTypeGroup)] = []
            for p in Self.presets where seen.insert(p.ext).inserted { tasks.append((p.ext, p.description, p.group)) }
            for raw in customExtensions { if let n = Self.normalizeExtension(raw), seen.insert(n).inserted { tasks.append((n, nil, .custom)) } }
            return DiskScanner.parallelMap(tasks) { self.inspectExtension($0.0, description: $0.1, group: $0.2) }.compactMap { $0 }
        }.value
    }

    private func validatedApp(_ u: URL) -> URL? { let s = u.standardizedFileURL; return (s.pathExtension.lowercased() == "app" && FileManager.default.fileExists(atPath: s.path)) ? s : nil }

    public func setDefaultApplication(_ appURL: URL, forExtension ext: String) async -> (succeeded: Bool, message: String) {
        guard let app = validatedApp(appURL) else { return (false, "所選的項目不是有效的 macOS 應用程式（.app）") }
        guard let norm = Self.normalizeExtension(ext), let ut = UTType(filenameExtension: norm) else { return (false, "無效的副檔名：\(ext)") }
        do { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: ut); return (true, "已將所有 .\(norm) 檔案的預設開啟軟體設為「\(Self.appDisplayName(for: app))」") }
        catch { return (false, "設定 .\(norm) 預設軟體失敗：\(error.localizedDescription)") }
    }

    public func batchSetDefaultApplication(_ appURL: URL, forExtensions exts: [String]) async -> (succeeded: Int, failed: Int, message: String) {
        guard let app = validatedApp(appURL) else { return (0, exts.count, "所選的項目不是有效的 macOS 應用程式（.app）") }
        let name = Self.appDisplayName(for: app); var ok = 0, fail = 0
        for ext in exts {
            guard let norm = Self.normalizeExtension(ext), let ut = UTType(filenameExtension: norm) else { fail += 1; continue }
            do { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: ut); ok += 1 } catch { fail += 1 }
        }
        return fail == 0 ? (ok, 0, "已成功將 \(ok) 種副檔名批次設為以「\(name)」開啟！") : (ok, fail, "已將 \(ok) 種副檔名設為「\(name)」，另有 \(fail) 種系統不支援變更")
    }
}
