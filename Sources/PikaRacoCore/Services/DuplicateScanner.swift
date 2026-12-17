import CryptoKit
import Darwin
import Foundation

public struct DuplicateScanProgress: Sendable {
    public let stage: String; public let processedFiles, candidateGroups: Int
    public init(stage: String, processedFiles: Int, candidateGroups: Int) { self.stage = stage; self.processedFiles = processedFiles; self.candidateGroups = candidateGroups }
}

public struct DuplicateScanner: Sendable {
    private static let directFullThreshold: Int64 = 32 * 1024, sampleBytes = 4096
    private static let skippedDirs: Set<String> = [".git", "node_modules", ".Trash", "Library", ".build", "DerivedData", "Pods"]
    private static let hexLUT: [UInt8] = Array("0123456789abcdef".utf8)
    public init() {}

    public func scan(in rootURLs: [URL], minFileSize: Int64 = 1 * 1024 * 1024, progress: (@Sendable (DuplicateScanProgress) -> Void)? = nil) async -> [DuplicateGroup] {
        await Task.detached(priority: .userInitiated) { Self.scanSync(in: rootURLs, minFileSize: max(0, minFileSize), progress: progress) }.value
    }

    private struct Candidate: Sendable { let path: String; let size: Int64; let modified: Date }

    private static func scanSync(in rootURLs: [URL], minFileSize: Int64, progress: (@Sendable (DuplicateScanProgress) -> Void)?) -> [DuplicateGroup] {
        var bySize: [Int64: [Candidate]] = [:], seenInodes: Set<InodeKey> = [], scanned = 0
        for root in rootURLs {
            DiskScanner.walkRegularFiles(at: root, minLogicalSize: minFileSize, skipDirName: { skippedDirs.contains($0) || $0.hasSuffix(".app") || $0.hasSuffix(".bundle") || $0.hasSuffix(".framework") }) { f in
                guard seenInodes.insert(f.inode).inserted else { return }
                bySize[f.logicalSize, default: []].append(Candidate(path: f.path, size: f.logicalSize, modified: Date(timeIntervalSince1970: f.mtime)))
                scanned += 1; if scanned % 400 == 0 { progress?(DuplicateScanProgress(stage: "正在依檔案大小分組...", processedFiles: scanned, candidateGroups: 0)) }
            }
        }
        let s1 = bySize.values.filter { $0.count >= 2 }.flatMap { $0 }; guard !s1.isEmpty else { return [] }
        progress?(DuplicateScanProgress(stage: "正在平行計算快速特徵雜湊...", processedFiles: scanned, candidateGroups: s1.count))
        let s2 = DiskScanner.parallelMap(s1) { $0.size <= directFullThreshold ? fullSHA256(path: $0.path) : sampleHash(path: $0.path, fileSize: $0.size) }
        var full: [String: [Candidate]] = [:], partial: [String: [Candidate]] = [:]
        for (c, h) in zip(s1, s2) { guard let h else { continue }; if c.size <= directFullThreshold { full[h, default: []].append(c) } else { partial["\(c.size)_\(h)", default: []].append(c) } }
        let s3 = partial.values.filter { $0.count >= 2 }.flatMap { $0 }
        if !s3.isEmpty {
            progress?(DuplicateScanProgress(stage: "正在平行驗證完整 SHA-256...", processedFiles: scanned, candidateGroups: s3.count))
            for (c, h) in zip(s3, DiskScanner.parallelMap(s3) { fullSHA256(path: $0.path) }) { if let h { full[h, default: []].append(c) } }
        }
        return full.compactMap { d, b -> DuplicateGroup? in
            guard b.count >= 2 else { return nil }
            let sorted = b.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
            return DuplicateGroup(sha256: d, fileSize: sorted[0].size, files: sorted.enumerated().map { DuplicateFileEntry(url: URL(fileURLWithPath: $1.path), size: $1.size, modifiedDate: $1.modified, isSelectedForTrash: $0 > 0) })
        }.sorted { $0.reclaimableSize > $1.reclaimableSize }
    }

    private static func sampleHash(path: String, fileSize: Int64) -> String? {
        let fd = open(path, O_RDONLY); guard fd >= 0 else { return nil }; defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: sampleBytes), hasher = SHA256()
        for off in [off_t(0), off_t(max(0, (fileSize - Int64(sampleBytes)) / 2)), off_t(max(0, fileSize - Int64(sampleBytes)))] {
            let n = pread(fd, &buf, sampleBytes, off); guard n > 0 else { return nil }
            buf.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(start: $0.baseAddress, count: n)) }
        }
        return hexString(hasher.finalize())
    }

    public static func fullSHA256(url: URL) -> String? { fullSHA256(path: url.standardizedFileURL.path) }
    public static func fullSHA256(path: String) -> String? {
        let fd = open(path, O_RDONLY); guard fd >= 0 else { return nil }; defer { close(fd) }
        let chunk = 256 * 1024, raw = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16); defer { raw.deallocate() }
        var hasher = SHA256()
        while true { let n = read(fd, raw, chunk); if n == 0 { break }; if n < 0 { return nil }; hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw, count: n)) }
        return hexString(hasher.finalize())
    }

    @inline(__always) public static func hexString(_ digest: SHA256.Digest) -> String {
        String(unsafeUninitializedCapacity: 64) { dst in
            var i = 0; for b in digest { dst[i] = hexLUT[Int(b >> 4)]; dst[i + 1] = hexLUT[Int(b & 0x0F)]; i += 2 }; return 64
        }
    }
}
