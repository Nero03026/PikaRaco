import Darwin
import Foundation

public struct LargeFilesScanner: Sendable {
    private static let skippedDirs: Set<String> = ["Library", ".Trash", ".git", "node_modules", ".npm", ".cargo", "Pods"]

    public init() {}

    /// Parallel Space Lens directory explorer.
    public func scanDirectoryNodes(at rootURL: URL) async -> [SpaceNode] {
        await Task.detached(priority: .userInitiated) {
            let children = DiskScanner.immediateChildren(at: rootURL).filter {
                (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
            }
            let sizes = DiskScanner.parallelSizes(for: children)
            return zip(children, sizes).compactMap { child, size -> SpaceNode? in
                guard size > 0 else { return nil }
                let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                let isDir = (vals?.isDirectory == true) && (vals?.isPackage != true)
                let count = isDir ? DiskScanner.immediateChildren(at: child).count : 1
                return SpaceNode(name: child.lastPathComponent, url: child, size: size, isDirectory: isDir, itemCount: count)
            }.sorted { $0.size > $1.size }
        }.value
    }

    /// Ultra-fast POSIX `fts` large & old file finder.
    public func scanLargeAndOldFiles(
        in rootURL: URL,
        minSizeBytes: Int64 = 50 * 1024 * 1024,
        minAgeDays: Int = 0,
        maxResults: Int = 300
    ) async -> [LargeFileItem] {
        await Task.detached(priority: .userInitiated) {
            let rootPath = rootURL.standardizedFileURL.path
            let cutoff: TimeInterval? = minAgeDays > 0
                ? Date().timeIntervalSince1970 - Double(minAgeDays) * 86_400
                : nil

            var items: [LargeFileItem] = []
            rootPath.withCString { cPath in
                var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
                defer { free(paths[0]) }
                guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
                defer { fts_close(tree) }

                while let ent = fts_read(tree) {
                    if Task.isCancelled { return }
                    let info = ent.pointee.fts_info
                    if info == FTS_D && ent.pointee.fts_level > 0 {
                        let name = withUnsafePointer(to: &ent.pointee.fts_name) { String(cString: $0) }
                        if Self.skippedDirs.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".bundle") {
                            fts_set(tree, ent, FTS_SKIP)
                        }
                        continue
                    }
                    guard info == FTS_F, let statPtr = ent.pointee.fts_statp else { continue }
                    let st = statPtr.pointee
                    let blocks = Int64(st.st_blocks) * 512
                    let size = blocks > 0 ? blocks : Int64(st.st_size)
                    guard size >= minSizeBytes else { continue }

                    let mtime = TimeInterval(st.st_mtimespec.tv_sec)
                    let atime = TimeInterval(st.st_atimespec.tv_sec)
                    if let cutoff, max(mtime, atime) > cutoff { continue }

                    let url = URL(fileURLWithPath: String(cString: ent.pointee.fts_path))
                    items.append(LargeFileItem(
                        url: url, name: url.lastPathComponent, size: size,
                        modifiedDate: Date(timeIntervalSince1970: mtime),
                        lastAccessedDate: Date(timeIntervalSince1970: atime),
                        fileExtension: url.pathExtension.lowercased()
                    ))
                }
            }
            items.sort { $0.size > $1.size }
            return items.count > maxResults ? Array(items.prefix(maxResults)) : items
        }.value
    }
}
