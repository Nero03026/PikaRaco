import Foundation

public struct PermissionService: Sendable {
    public init() {}

    /// Non-invasive check to estimate whether Full Disk Access is granted.
    public func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let testPaths = [
            home.appendingPathComponent("Library/Safari/Bookmarks.plist").path,
            home.appendingPathComponent("Library/Safari").path,
            "/Library/Application Support/com.apple.TCC/TCC.db"
        ]

        for path in testPaths {
            if fm.fileExists(atPath: path) && fm.isReadableFile(atPath: path) {
                return true
            }
        }

        // Fallback: try listing ~/.Trash
        let trashURL = home.appendingPathComponent(".Trash")
        if (try? fm.contentsOfDirectory(atPath: trashURL.path)) != nil {
            return true
        }
        return false
    }

    public var fullDiskAccessSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    }

    public var loginItemsSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
    }
}
