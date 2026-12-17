import Darwin
import Foundation

public struct InodeKey: Hashable, Sendable {
    public let dev: Int32; public let ino: UInt64
    public init(dev: Int32, ino: UInt64) { self.dev = dev; self.ino = ino }
}

public struct ScannedFileEntry {
    public let path: String; public let logicalSize, allocatedSize: Int64
    public let mtime, atime: TimeInterval; public let inode: InodeKey; public let linkCount: UInt32
}

public enum DiskScanner {
    public static func itemSizeSync(at url: URL) -> Int64 {
        let path = url.standardizedFileURL.path; var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }
        switch st.st_mode & S_IFMT {
        case S_IFLNK: return Int64(st.st_size)
        case S_IFREG: return allocatedBytes(from: st)
        case S_IFDIR: break
        default: return 0
        }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW); guard fd >= 0 else { return 0 }
        var seen: Set<InodeKey> = [], total: Int64 = 0
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 65_536, alignment: 8); defer { buf.deallocate() }
        let ok = traverseBulk(fd: fd, dirPath: nil, rootDev: st.st_dev, withTimes: false, buf: buf, bufSize: 65_536, skipDir: nil) { _, _, alloc, _, _, inode, nlink in
            if nlink <= 1 || seen.insert(inode).inserted { total = saturatingAdd(total, alloc) }
        }
        return ok ? total : ftsSizeFallback(path: path)
    }

    public static func walkRegularFiles(at rootURL: URL, minLogicalSize: Int64 = 0, minAllocatedSize: Int64 = 0, skipDirName: @escaping (String) -> Bool, visit: (ScannedFileEntry) -> Void) {
        let rootPath = rootURL.standardizedFileURL.path; var st = stat()
        guard lstat(rootPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        let fd = open(rootPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW); guard fd >= 0 else { return }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 65_536, alignment: 8); defer { buf.deallocate() }
        _ = traverseBulk(fd: fd, dirPath: rootPath, rootDev: st.st_dev, withTimes: true, buf: buf, bufSize: 65_536, skipDir: skipDirName) { makePath, dLen, alloc, mt, at, inode, nlink in
            if dLen >= minLogicalSize && alloc >= minAllocatedSize { visit(ScannedFileEntry(path: makePath(), logicalSize: dLen, allocatedSize: alloc, mtime: mt, atime: at, inode: inode, linkCount: nlink)) }
        }
    }

    private static func traverseBulk(
        fd: Int32, dirPath: String?, rootDev: Int32, withTimes: Bool, buf: UnsafeMutableRawPointer, bufSize: Int,
        skipDir: ((String) -> Bool)?, onFile: (() -> String, Int64, Int64, TimeInterval, TimeInterval, InodeKey, UInt32) -> Void
    ) -> Bool {
        defer { close(fd) }
        var al = attrlist(); al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID) | (withTimes ? attrgroup_t(ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME) : 0)
        al.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
        var subDirs: [(Int32, String?)] = []; let prefix = dirPath.map { $0 == "/" ? "/" : $0 + "/" }

        @inline(__always) func read<T>(_ cur: inout UnsafeMutableRawPointer, _ mask: attrgroup_t, _ flag: Int32, _ fallback: T) -> T {
            guard (mask & attrgroup_t(flag)) != 0 else { return fallback }
            let val = cur.loadUnaligned(as: T.self); cur = cur.advanced(by: MemoryLayout<T>.stride); return val
        }

        while !Task.isCancelled {
            let count = getattrlistbulk(fd, &al, buf, bufSize, 0)
            if count == 0 { break }; if count < 0 { return false }
            var ptr = buf
            for _ in 0..<Int(count) {
                let entryLen = Int(ptr.load(as: UInt32.self))
                var cur = ptr.advanced(by: 4)
                let ret = cur.load(as: attribute_set_t.self); cur = cur.advanced(by: MemoryLayout<attribute_set_t>.stride)
                var namePtr: UnsafePointer<CChar>?
                if (ret.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
                    let ref = cur.load(as: attrreference_t.self)
                    namePtr = UnsafePointer(cur.advanced(by: Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                    cur = cur.advanced(by: MemoryLayout<attrreference_t>.stride)
                }
                let dev = read(&cur, ret.commonattr, ATTR_CMN_DEVID, rootDev)
                let objType = read(&cur, ret.commonattr, ATTR_CMN_OBJTYPE, UInt32(0))
                let mt = read(&cur, ret.commonattr, ATTR_CMN_MODTIME, timespec())
                let at = read(&cur, ret.commonattr, ATTR_CMN_ACCTIME, timespec())
                let fileID = read(&cur, ret.commonattr, ATTR_CMN_FILEID, UInt64(0))

                if objType == UInt32(VREG.rawValue), let cName = namePtr {
                    let nlink = read(&cur, ret.fileattr, ATTR_FILE_LINKCOUNT, UInt32(1))
                    let alloc = read(&cur, ret.fileattr, ATTR_FILE_ALLOCSIZE, Int64(0))
                    let dLen = read(&cur, ret.fileattr, ATTR_FILE_DATALENGTH, Int64(0))
                    onFile({ (prefix ?? "") + String(cString: cName) }, dLen, alloc > 0 ? alloc : dLen, TimeInterval(mt.tv_sec) + TimeInterval(mt.tv_nsec) / 1e9, TimeInterval(at.tv_sec) + TimeInterval(at.tv_nsec) / 1e9, InodeKey(dev: dev, ino: fileID), nlink)
                } else if objType == UInt32(VDIR.rawValue), dev == rootDev, let cName = namePtr {
                    let subPath: String? = skipDir.flatMap { skip in let n = String(cString: cName); return skip(n) ? nil : ((prefix ?? "") + n) }
                    if skipDir == nil || subPath != nil {
                        let cfd = openat(fd, cName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                        if cfd >= 0 { subDirs.append((cfd, subPath)) }
                    }
                }
                ptr = ptr.advanced(by: entryLen)
            }
        }
        for (sfd, sp) in subDirs where !Task.isCancelled { _ = traverseBulk(fd: sfd, dirPath: sp, rootDev: rootDev, withTimes: withTimes, buf: buf, bufSize: bufSize, skipDir: skipDir, onFile: onFile) }
        return true
    }

    private static func ftsSizeFallback(path: String) -> Int64 {
        path.withCString { cPath in
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]; defer { free(paths[0]) }
            guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }; defer { fts_close(tree) }
            var total: Int64 = 0, seen: Set<InodeKey> = []
            while let ent = fts_read(tree) {
                guard ent.pointee.fts_info == FTS_F, let st = ent.pointee.fts_statp?.pointee else { continue }
                if st.st_nlink <= 1 || seen.insert(InodeKey(dev: st.st_dev, ino: st.st_ino)).inserted { total = saturatingAdd(total, allocatedBytes(from: st)) }
            }
            return total
        }
    }

    public static func parallelSizes(for urls: [URL]) -> [Int64] { parallelMap(urls) { itemSizeSync(at: $0) } }
    public static func parallelMap<T: Sendable, R: Sendable>(_ items: [T], _ transform: @Sendable (T) -> R) -> [R] {
        guard items.count > 1 else { return items.map(transform) }
        let buf = UnsafeMutableBufferPointer<R?>.allocate(capacity: items.count); buf.initialize(repeating: nil); defer { buf.deinitialize(); buf.deallocate() }
        nonisolated(unsafe) let out = buf; DispatchQueue.concurrentPerform(iterations: items.count) { out[$0] = transform(items[$0]) }
        return (0..<items.count).map { buf[$0]! }
    }
    public static func discoverApps(in roots: [URL]) -> [URL] {
        let fm = FileManager.default; var out: [URL] = [], seen: Set<String> = []
        func add(_ u: URL) { if u.pathExtension.lowercased() == "app" && seen.insert(u.standardizedFileURL.path.lowercased()).inserted { out.append(u) } }
        for root in roots where fm.fileExists(atPath: root.path) {
            for item in immediateChildren(at: root) {
                if item.pathExtension.lowercased() == "app" { add(item) }
                else if let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]), v.isDirectory == true, v.isPackage != true, v.isSymbolicLink != true { immediateChildren(at: item).forEach(add) }
            }
        }
        return out
    }
    public static func directoryContentsSizeSync(at url: URL) -> Int64 { itemSizeSync(at: url) }
    public static func itemSize(at url: URL) async -> Int64 { await Task.detached(priority: .utility) { itemSizeSync(at: url) }.value }
    public static func immediateChildren(at url: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey], options: [])) ?? [] }
    @inline(__always) private static func allocatedBytes(from st: stat) -> Int64 { let b = Int64(st.st_blocks) * 512; return b > 0 ? b : Int64(st.st_size) }
}
