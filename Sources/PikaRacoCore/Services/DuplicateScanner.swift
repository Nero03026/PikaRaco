import CryptoKit
import Darwin
import Foundation

public struct DuplicateScanProgress: Sendable {
    public let stage: String
    public let processedFiles: Int
    public let candidateGroups: Int

    public init(stage: String, processedFiles: Int, candidateGroups: Int) {
        self.stage = stage; self.processedFiles = processedFiles; self.candidateGroups = candidateGroups
    }
}

public struct DuplicateScanner: Sendable {
    private static let partialThreshold: Int64 = 128 * 1024
    private static let skippedDirs: Set<String> = [
        ".git", "node_modules", ".Trash", "Library", ".build", "DerivedData", "Pods"
    ]

    public init() {}

    /// High-speed 3-stage parallel duplicate finder:
    /// 1) POSIX `fts` size grouping + hardlink `(st_dev, st_ino)` deduplication (fixes Counterexample #4!)
    /// 2) Parallel partial SHA-256 (or direct full SHA-256 when `size <= 128 KB`, skipping Stage 3!)
    /// 3) Parallel full streaming SHA-256 for large partial-hash collisions (Invariant I5)
    public func scan(
        in rootURLs: [URL],
        minFileSize: Int64 = 1 * 1024 * 1024,
        progress: (@Sendable (DuplicateScanProgress) -> Void)? = nil
    ) async -> [DuplicateGroup] {
        await Task.detached(priority: .userInitiated) {
            Self.scanSync(in: rootURLs, minFileSize: minFileSize, progress: progress)
        }.value
    }

    private struct CandidateFile: Sendable {
        let url: URL
        let size: Int64
        let modified: Date
    }

    private static func scanSync(
        in rootURLs: [URL],
        minFileSize: Int64,
        progress: (@Sendable (DuplicateScanProgress) -> Void)?
    ) -> [DuplicateGroup] {
        var filesBySize: [Int64: [CandidateFile]] = [:]
        var seenInodes: Set<InodeKey> = []
        var scannedCount = 0

        // Stage 1: POSIX fts walk (zero ObjC enumerator overhead, hardlink dedup)
        for rootURL in rootURLs {
            let rootPath = rootURL.standardizedFileURL.path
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
                        if skippedDirs.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".bundle") || name.hasSuffix(".framework") {
                            fts_set(tree, ent, FTS_SKIP)
                        }
                        continue
                    }
                    guard info == FTS_F, let statPtr = ent.pointee.fts_statp else { continue }
                    let st = statPtr.pointee
                    let size = Int64(st.st_size)
                    guard size >= minFileSize else { continue }

                    // Invariant I3: Hardlinks pointing to the same inode do NOT waste extra disk space!
                    let inode = InodeKey(dev: st.st_dev, ino: st.st_ino)
                    guard seenInodes.insert(inode).inserted else { continue }

                    let path = String(cString: ent.pointee.fts_path)
                    let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
                    filesBySize[size, default: []].append(CandidateFile(url: URL(fileURLWithPath: path), size: size, modified: mtime))
                    scannedCount += 1

                    if scannedCount % 400 == 0 {
                        progress?(DuplicateScanProgress(stage: "正在依檔案大小分組...", processedFiles: scannedCount, candidateGroups: 0))
                    }
                }
            }
        }

        let stage1Candidates = filesBySize.values.filter { $0.count >= 2 }.flatMap { $0 }
        guard !stage1Candidates.isEmpty else { return [] }
        progress?(DuplicateScanProgress(stage: "正在平行計算快速特徵雜湊...", processedFiles: scannedCount, candidateGroups: stage1Candidates.count))

        // Stage 2: Parallel partial hash (for <= 128 KB files, directly computes full SHA-256!)
        let partialDigests = parallelMap(stage1Candidates) { file -> String? in
            if file.size <= partialThreshold { return fullSHA256(url: file.url) }
            return partialHash(url: file.url, fileSize: file.size)
        }

        var fullBuckets: [String: [CandidateFile]] = [:]
        var largePartialBuckets: [String: [CandidateFile]] = [:]

        for (file, digest) in zip(stage1Candidates, partialDigests) {
            guard let digest else { continue }
            if file.size <= partialThreshold {
                fullBuckets[digest, default: []].append(file)
            } else {
                largePartialBuckets["\(file.size)_\(digest)", default: []].append(file)
            }
        }

        // Stage 3: Parallel full streaming SHA-256 only for >128 KB partial-hash collisions
        let stage3Candidates = largePartialBuckets.values.filter { $0.count >= 2 }.flatMap { $0 }
        if !stage3Candidates.isEmpty {
            progress?(DuplicateScanProgress(stage: "正在平行驗證完整 SHA-256...", processedFiles: scannedCount, candidateGroups: stage3Candidates.count))
            let fullDigests = parallelMap(stage3Candidates) { fullSHA256(url: $0.url) }
            for (file, digest) in zip(stage3Candidates, fullDigests) {
                guard let digest else { continue }
                fullBuckets[digest, default: []].append(file)
            }
        }

        return fullBuckets.compactMap { digest, bucket -> DuplicateGroup? in
            guard bucket.count >= 2 else { return nil }
            let sorted = bucket.sorted { $0.modified > $1.modified }
            let entries = sorted.enumerated().map { idx, item in
                DuplicateFileEntry(url: item.url, size: item.size, modifiedDate: item.modified, isSelectedForTrash: idx > 0)
            }
            return DuplicateGroup(sha256: digest, fileSize: sorted[0].size, files: entries)
        }.sorted { $0.reclaimableSize > $1.reclaimableSize }
    }

    private static func parallelMap<T: Sendable, R: Sendable>(_ items: [T], _ transform: @Sendable (T) -> R) -> [R] {
        guard items.count > 1 else { return items.map(transform) }
        let storage = UnsafeMutableBufferPointer<R?>.allocate(capacity: items.count)
        storage.initialize(repeating: nil)
        defer { storage.deinitialize(); storage.deallocate() }
        nonisolated(unsafe) let out = storage
        DispatchQueue.concurrentPerform(iterations: items.count) { idx in
            out[idx] = transform(items[idx])
        }
        return storage.compactMap { $0 }
    }

    private static func partialHash(url: URL, fileSize: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let chunkSize = 64 * 1024
        var hasher = SHA256()
        guard let head = try? handle.read(upToCount: chunkSize) else { return nil }
        hasher.update(data: head)
        let tailOffset = UInt64(max(0, fileSize - Int64(chunkSize)))
        try? handle.seek(toOffset: tailOffset)
        if let tail = try? handle.read(upToCount: chunkSize) { hasher.update(data: tail) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func fullSHA256(url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try? handle.read(upToCount: 512 * 1024), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
