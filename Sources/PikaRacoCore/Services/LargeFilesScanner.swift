import Foundation

public struct LargeFilesScanner: Sendable {
    private static let skippedDirs: Set<String> = ["Library", ".Trash", ".git", "node_modules", ".npm", ".cargo", "Pods"]
    public init() {}

    public func scanDirectoryNodes(at rootURL: URL) async -> [SpaceNode] {
        await Task.detached(priority: .userInitiated) {
            let children = DiskScanner.immediateChildren(at: rootURL).filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
            return zip(children, DiskScanner.parallelSizes(for: children)).compactMap { c, sz -> SpaceNode? in
                guard sz > 0 else { return nil }
                let v = try? c.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]), isDir = (v?.isDirectory == true) && (v?.isPackage != true)
                return SpaceNode(name: c.lastPathComponent, url: c, size: sz, isDirectory: isDir, itemCount: isDir ? DiskScanner.immediateChildren(at: c).count : 1)
            }.sorted { $0.size > $1.size }
        }.value
    }

    public func scanLargeAndOldFiles(in rootURL: URL, minSizeBytes: Int64 = 50 * 1024 * 1024, minAgeDays: Int = 0, maxResults: Int = 300) async -> [LargeFileItem] {
        await Task.detached(priority: .userInitiated) {
            let cap = max(0, maxResults); guard cap > 0 else { return [] }
            let cutoff: TimeInterval? = minAgeDays > 0 ? Date().timeIntervalSince1970 - Double(minAgeDays) * 86_400 : nil
            var items: [LargeFileItem] = [], seen: Set<InodeKey> = []
            DiskScanner.walkRegularFiles(at: rootURL, minAllocatedSize: max(0, minSizeBytes), skipDirName: { Self.skippedDirs.contains($0) || $0.hasSuffix(".app") || $0.hasSuffix(".bundle") }) { f in
                if let cutoff, max(f.mtime, f.atime) > cutoff { return }
                if f.linkCount > 1 && !seen.insert(f.inode).inserted { return }
                let u = URL(fileURLWithPath: f.path)
                items.append(LargeFileItem(url: u, name: u.lastPathComponent, size: f.allocatedSize, modifiedDate: Date(timeIntervalSince1970: f.mtime), lastAccessedDate: Date(timeIntervalSince1970: f.atime), fileExtension: u.pathExtension.lowercased()))
            }
            items.sort { $0.size > $1.size }
            return items.count > cap ? Array(items.prefix(cap)) : items
        }.value
    }
}
