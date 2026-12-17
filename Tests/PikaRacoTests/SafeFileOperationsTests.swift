import Foundation
import Testing
@testable import PikaRacoCore

@Suite("SafeFileOperations Safety Tests")
struct SafeFileOperationsTests {
    let safeOps = SafeFileOperations()

    @Test("Protected system and root user paths are strictly blocked")
    func testProtectedPathsBlocked() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let protectedURLs: [URL] = [
            URL(fileURLWithPath: "/"),
            URL(fileURLWithPath: "/System"),
            URL(fileURLWithPath: "/System/Library/CoreServices"),
            URL(fileURLWithPath: "/usr/bin/env"),
            URL(fileURLWithPath: "/Applications"),
            home,
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Library"),
            home.appendingPathComponent("Library/Caches"),
            home.appendingPathComponent("Library/Keychains/login.keychain-db")
        ]

        for url in protectedURLs {
            #expect(safeOps.isProtectedPath(url), "Expected \(url.path) to be protected")
            let entry = safeOps.moveItemToTrash(at: url)
            #expect(!entry.succeeded, "Expected moving \(url.path) to fail")
        }
    }

    @Test("Safe file inside temporary directory is moved to Trash")
    func testSafeMoveToTrash() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PikaRacoSafeTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let testFile = tempDir.appendingPathComponent("dummy_cache.tmp")
        let payload = Data(repeating: 0x41, count: 4096)
        try payload.write(to: testFile)

        #expect(!safeOps.isProtectedPath(testFile))

        let entry = safeOps.moveItemToTrash(at: testFile)
        #expect(entry.succeeded, "Expected temp file to be moved to Trash: \(entry.errorMessage ?? "")")
        #expect(!FileManager.default.fileExists(atPath: testFile.path))

        // Clean up the temporary test artifact from Trash so we leave no test debris behind
        if let trashedURL = entry.trashedURL {
            #expect(FileManager.default.fileExists(atPath: trashedURL.path))
            try? FileManager.default.removeItem(at: trashedURL)
        }
    }
}
