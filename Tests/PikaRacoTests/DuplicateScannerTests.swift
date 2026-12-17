import Foundation
import Testing
@testable import PikaRacoCore

@Suite("DuplicateScanner & SystemMonitor Tests")
struct DuplicateScannerTests {
    @Test("3-stage duplicate scanner accurately distinguishes identical vs same-size files")
    func testDuplicateDetection() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PikaRacoDupTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileA = tempDir.appendingPathComponent("copy_a.bin")
        let fileB = tempDir.appendingPathComponent("copy_b.bin")
        let sameSizeDifferent = tempDir.appendingPathComponent("diff_same_size.bin")
        let uniqueSize = tempDir.appendingPathComponent("unique.bin")

        let data1 = Data(repeating: 0x2A, count: 200_000)
        var data2 = Data(repeating: 0x2A, count: 200_000)
        data2[100_000] = 0xFF // Same head and tail, different middle byte (tests Stage 3 full hash!)
        let data3 = Data(repeating: 0x11, count: 150_000)

        try data1.write(to: fileA)
        try data1.write(to: fileB)
        try data2.write(to: sameSizeDifferent)
        try data3.write(to: uniqueSize)

        let scanner = DuplicateScanner()
        let groups = await scanner.scan(in: [tempDir], minFileSize: 1024)

        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(group.files.count == 2)
        #expect(group.fileSize == 200_000)

        let paths = Set(group.files.map { $0.url.lastPathComponent })
        #expect(paths == Set(["copy_a.bin", "copy_b.bin"]))

        // Verify smart selection keeps exactly 1 copy unselected and marks 1 for Trash
        let selectedForTrash = group.files.filter(\.isSelectedForTrash)
        #expect(selectedForTrash.count == 1)
    }

    @Test("SystemMonitorService returns valid memory and disk metrics")
    func testSystemMonitorMetrics() async {
        let monitor = SystemMonitorService()
        let metrics = await monitor.sampleMetrics()

        #expect(metrics.totalMemoryBytes > 0)
        #expect(metrics.totalDiskBytes > 0)
        #expect(metrics.availableDiskBytes >= 0)
        #expect(metrics.uptimeSeconds > 0)
    }
}
