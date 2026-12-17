import AppKit
import Foundation
import UniformTypeIdentifiers

public struct DefaultAppsService: Sendable {
    public init() {}

    public struct PresetSpec: Sendable {
        public let ext: String
        public let description: String
        public let group: FileTypeGroup
    }

    public static let presets: [PresetSpec] = [
        // 程式碼與文字
        PresetSpec(ext: "txt", description: "純文字檔", group: .code),
        PresetSpec(ext: "md", description: "Markdown 文件", group: .code),
        PresetSpec(ext: "json", description: "JSON 資料檔", group: .code),
        PresetSpec(ext: "yaml", description: "YAML 設定檔", group: .code),
        PresetSpec(ext: "xml", description: "XML 標記檔", group: .code),
        PresetSpec(ext: "csv", description: "CSV 表格資料", group: .code),
        PresetSpec(ext: "log", description: "系統與程式日誌", group: .code),
        PresetSpec(ext: "sh", description: "Shell 腳本", group: .code),
        PresetSpec(ext: "py", description: "Python 程式碼", group: .code),
        PresetSpec(ext: "js", description: "JavaScript 程式碼", group: .code),
        PresetSpec(ext: "ts", description: "TypeScript 程式碼", group: .code),
        PresetSpec(ext: "swift", description: "Swift 程式碼", group: .code),
        PresetSpec(ext: "html", description: "HTML 網頁檔", group: .code),
        PresetSpec(ext: "css", description: "CSS 樣式表", group: .code),
        PresetSpec(ext: "sql", description: "SQL 資料庫腳本", group: .code),

        // 文件與電子書
        PresetSpec(ext: "pdf", description: "PDF 文件", group: .documents),
        PresetSpec(ext: "docx", description: "Word 文件", group: .documents),
        PresetSpec(ext: "xlsx", description: "Excel 試算表", group: .documents),
        PresetSpec(ext: "pptx", description: "PowerPoint 簡報", group: .documents),
        PresetSpec(ext: "rtf", description: "RTF 格式文字", group: .documents),
        PresetSpec(ext: "epub", description: "EPUB 電子書", group: .documents),

        // 影片媒體
        PresetSpec(ext: "mp4", description: "MP4 影片", group: .video),
        PresetSpec(ext: "mov", description: "QuickTime 影片", group: .video),
        PresetSpec(ext: "mkv", description: "MKV 高畫質影片", group: .video),
        PresetSpec(ext: "avi", description: "AVI 影片", group: .video),
        PresetSpec(ext: "webm", description: "WebM 網頁影片", group: .video),

        // 音訊媒體
        PresetSpec(ext: "mp3", description: "MP3 音訊", group: .audio),
        PresetSpec(ext: "wav", description: "WAV 無損音訊", group: .audio),
        PresetSpec(ext: "flac", description: "FLAC 無損音樂", group: .audio),
        PresetSpec(ext: "m4a", description: "M4A 音訊", group: .audio),

        // 圖片與設計
        PresetSpec(ext: "png", description: "PNG 圖片", group: .images),
        PresetSpec(ext: "jpg", description: "JPEG 圖片", group: .images),
        PresetSpec(ext: "webp", description: "WebP 圖片", group: .images),
        PresetSpec(ext: "gif", description: "GIF 動態圖", group: .images),
        PresetSpec(ext: "heic", description: "Apple HEIC 照片", group: .images),
        PresetSpec(ext: "svg", description: "SVG 向量圖", group: .images),

        // 壓縮檔
        PresetSpec(ext: "zip", description: "ZIP 壓縮檔", group: .archives),
        PresetSpec(ext: "rar", description: "RAR 壓縮檔", group: .archives),
        PresetSpec(ext: "7z", description: "7-Zip 壓縮檔", group: .archives),
        PresetSpec(ext: "tar", description: "TAR 封存檔", group: .archives),
        PresetSpec(ext: "gz", description: "GZip 壓縮檔", group: .archives)
    ]

    /// Normalizes a user-entered file extension (e.g. " .JSON " -> "json"). Rejects paths or invalid characters.
    public static func normalizeExtension(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.lowercased()
        guard !cleaned.isEmpty, cleaned.count <= 24 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+-_"))
        guard cleaned.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return cleaned
    }

    public static func appDisplayName(for appURL: URL) -> String {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        if let plist = NSDictionary(contentsOf: plistURL) as? [String: Any],
           let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
           !name.isEmpty {
            return name
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    public func inspectExtension(_ ext: String, description: String? = nil, group: FileTypeGroup = .custom) -> FileAssociationItem? {
        guard let normalized = Self.normalizeExtension(ext),
              let utType = UTType(filenameExtension: normalized) else {
            return nil
        }

        let ws = NSWorkspace.shared
        let defaultURL = ws.urlForApplication(toOpen: utType)?.standardizedFileURL
        var candidates = ws.urlsForApplications(toOpen: utType).map(\.standardizedFileURL)

        // Ensure current default app is always present and deduplicate by path
        if let def = defaultURL, !candidates.contains(def) {
            candidates.insert(def, at: 0)
        }
        var seen: Set<String> = []
        let uniqueCandidates = candidates
            .filter { seen.insert($0.path.lowercased()).inserted }
            .sorted { Self.appDisplayName(for: $0).localizedCaseInsensitiveCompare(Self.appDisplayName(for: $1)) == .orderedAscending }

        let desc = description ?? utType.localizedDescription ?? ".\(normalized.uppercased()) 檔案"
        return FileAssociationItem(
            fileExtension: normalized,
            utTypeIdentifier: utType.identifier,
            displayDescription: desc,
            group: group,
            defaultAppURL: defaultURL,
            defaultAppName: defaultURL.map(Self.appDisplayName(for:)),
            candidateAppURLs: uniqueCandidates
        )
    }

    public func scanAssociations(customExtensions: [String] = []) async -> [FileAssociationItem] {
        await Task.detached(priority: .userInitiated) {
            var items: [FileAssociationItem] = []
            var seenExts: Set<String> = []

            for spec in Self.presets {
                if seenExts.insert(spec.ext).inserted,
                   let item = self.inspectExtension(spec.ext, description: spec.description, group: spec.group) {
                    items.append(item)
                }
            }

            for raw in customExtensions {
                if let norm = Self.normalizeExtension(raw),
                   seenExts.insert(norm).inserted,
                   let item = self.inspectExtension(norm, description: nil, group: .custom) {
                    items.append(item)
                }
            }
            return items
        }.value
    }

    /// Sets the system-wide default application for a given file extension via macOS `NSWorkspace`.
    public func setDefaultApplication(_ appURL: URL, forExtension ext: String) async -> (succeeded: Bool, message: String) {
        let stdApp = appURL.standardizedFileURL
        guard stdApp.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: stdApp.path) else {
            return (false, "所選的項目不是有效的 macOS 應用程式（.app）")
        }
        guard let norm = Self.normalizeExtension(ext),
              let utType = UTType(filenameExtension: norm) else {
            return (false, "無效的副檔名：\(ext)")
        }

        let appName = Self.appDisplayName(for: stdApp)
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: stdApp, toOpen: utType)
            return (true, "已將所有 .\(norm) 檔案的預設開啟軟體設為「\(appName)」")
        } catch {
            return (false, "設定 .\(norm) 預設軟體失敗：\(error.localizedDescription)")
        }
    }

    /// Batch-applies one application to multiple extensions (e.g. entire Code or Video category).
    public func batchSetDefaultApplication(_ appURL: URL, forExtensions exts: [String]) async -> (succeeded: Int, failed: Int, message: String) {
        let stdApp = appURL.standardizedFileURL
        guard stdApp.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: stdApp.path) else {
            return (0, exts.count, "所選的項目不是有效的 macOS 應用程式（.app）")
        }

        let appName = Self.appDisplayName(for: stdApp)
        var ok = 0, fail = 0
        for ext in exts {
            guard let norm = Self.normalizeExtension(ext),
                  let utType = UTType(filenameExtension: norm) else {
                fail += 1
                continue
            }
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: stdApp, toOpen: utType)
                ok += 1
            } catch {
                fail += 1
            }
        }
        if fail == 0 {
            return (ok, 0, "已成功將 \(ok) 種副檔名批次設為以「\(appName)」開啟！")
        }
        return (ok, fail, "已將 \(ok) 種副檔名設為「\(appName)」，另有 \(fail) 種系統不支援變更")
    }
}
