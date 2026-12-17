import Darwin
import Foundation

public struct InodeKey: Hashable, Sendable {
    public let dev: Int32
    public let ino: UInt64
    public init(dev: Int32, ino: UInt64) { self.dev = dev; self.ino = ino }
}

public enum DiskScanner {
    /// Ultra-fast POSIX `fts` allocated disk size calculator:
    /// - Zero ObjC `FileManager.enumerator` / `URLResourceValues` heap allocations per file
    /// - `FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV` (never follows symlinks or crosses mount points)
    /// - Deduplicates hardlinks (`st_nlink > 1`) via `(st_dev, st_ino)` (Invariant I3)
    public static func itemSizeSync(at url: URL) -> Int64 {
        let path = url.standardizedFileURL.path
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }

        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK { return Int64(st.st_size) }
        if fileType == S_IFREG { return allocatedBytes(from: st) }
        guard fileType == S_IFDIR else { return 0 }

        return path.withCString { cPath in
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
            defer { free(paths[0]) }
            guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
            defer { fts_close(tree) }

            var total: Int64 = 0
            var seenHardlinks: Set<InodeKey> = []

            while let ent = fts_read(tree) {
                guard ent.pointee.fts_info == FTS_F, let statPtr = ent.pointee.fts_statp else { continue }
                let fileStat = statPtr.pointee
                if fileStat.st_nlink > 1 {
                    let key = InodeKey(dev: fileStat.st_dev, ino: fileStat.st_ino)
                    guard seenHardlinks.insert(key).inserted else { continue }
                }
                total += allocatedBytes(from: fileStat)
            }
            return total
        }
    }

    /// Computes sizes for many URLs concurrently across all CPU cores.
    public static func parallelSizes(for urls: [URL]) -> [Int64] {
        guard !urls.isEmpty else { return [] }
        if urls.count == 1 { return [itemSizeSync(at: urls[0])] }
        let count = urls.count
        let buffer = UnsafeMutableBufferPointer<Int64>.allocate(capacity: count)
        buffer.initialize(repeating: 0)
        defer { buffer.deallocate() }
        nonisolated(unsafe) let out = buffer

        DispatchQueue.concurrentPerform(iterations: count) { idx in
            out[idx] = itemSizeSync(at: urls[idx])
        }
        return Array(buffer)
    }

    public static func directoryContentsSizeSync(at url: URL) -> Int64 {
        itemSizeSync(at: url)
    }

    public static func itemSize(at url: URL) async -> Int64 {
        await Task.detached(priority: .utility) { itemSizeSync(at: url) }.value
    }

    public static func immediateChildren(at url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey],
            options: []
        )) ?? []
    }

    @inline(__always)
    private static func allocatedBytes(from st: stat) -> Int64 {
        let blocks = Int64(st.st_blocks) * 512
        return blocks > 0 ? blocks : Int64(st.st_size)
    }
}
