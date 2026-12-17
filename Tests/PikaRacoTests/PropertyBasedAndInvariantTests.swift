import AppKit
import CryptoKit
import Darwin
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PikaRacoCore

/// Deterministic SplitMix64 PRNG for 100% reproducible property-based tests.
private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64 = 0x5049_4B41_5241_434F) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func nextInt(_ upperBound: Int) -> Int { Int(next() % UInt64(max(1, upperBound))) }
    mutating func nextBool() -> Bool { (next() & 1) == 1 }
    mutating func randomCase(_ s: String) -> String {
        String(s.map { nextBool() ? Character($0.uppercased()) : Character($0.lowercased()) })
    }
}

@Suite("Property-Based Bug Regressions & Formal Invariant Proofs")
struct PropertyBasedAndInvariantTests {

    // MARK: - Invariant I1 (Counterexamples #1, #2 & I1-B): Protected Path Closure

    @Test("Invariant I1: 500 fuzzed case/slash/alias/Unicode permutations of protected paths (incl. /dev, /Library/Extensions) are ALWAYS blocked")
    func testInvariant1ProtectedPathClosure() {
        var rng = SplitMix64(seed: 101)
        let safeOps = SafeFileOperations()
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        let baseProtected = [
            "/", "/System", "/System/Library/CoreServices", "/usr/bin/env", "/bin/sh", "/sbin/mount",
            "/dev", "/dev/null", "/dev/disk0", "/cores",
            "/etc/hosts", "/private/etc/hosts", "/var/db/dslocal", "/private/var/db/test",
            "/Applications", "/Library", "/Library/LaunchDaemons", "/Library/LaunchAgents",
            "/Library/Preferences", "/Library/Extensions", "/Library/Extensions/Foo.kext",
            "/Library/Security", "/Library/Security/Trust Settings",
            home, "\(home)/Desktop", "\(home)/Documents", "\(home)/Library",
            "\(home)/Library/Caches", "\(home)/Library/Keychains/login.keychain-db", "\(home)/.Trash"
        ]

        for _ in 0..<500 {
            let raw = baseProtected[rng.nextInt(baseProtected.count)]
            var mutated = rng.randomCase(raw)
            if mutated != "/" && rng.nextBool() { mutated += String(repeating: "/", count: 1 + rng.nextInt(3)) }
            if mutated.hasPrefix("/") && mutated != "/" && rng.nextBool() { mutated = "/." + mutated }
            if rng.nextBool() { mutated = mutated.decomposedStringWithCanonicalMapping } // NFD permutation
            #expect(safeOps.isProtectedPath(URL(fileURLWithPath: mutated)), "Counterexample found for I1: \(mutated)")
        }
    }

    // MARK: - Invariant I2 (Counterexamples #3 & I2-B): Admin Allowlist Containment & Symlink-Escape Rejection

    @Test("Invariant I2: isAllowedAdminTrashPath rejects Safari symlink, nested .app, symlink escapes, and com.apple.*")
    func testInvariant2AdminAllowlistContainment() {
        let safeOps = SafeFileOperations()
        var rng = SplitMix64(seed: 202)

        let forbidden: [URL] = [
            URL(fileURLWithPath: "/Applications/Safari.app"),
            URL(fileURLWithPath: "/Applications/Xcode.app"),
            URL(fileURLWithPath: "/Applications/Foo.app/Contents/Helpers/Nested.app"),
            URL(fileURLWithPath: "/Library/LaunchDaemons/sub/com.vendor.plist"),
            URL(fileURLWithPath: "/Library/LaunchAgents/com.apple.anything.plist"),
            URL(fileURLWithPath: "/Library/PrivilegedHelperTools/COM.APPLE.Helper"),
            URL(fileURLWithPath: "/etc/hosts"),
            URL(fileURLWithPath: "/dev/null"),
            URL(fileURLWithPath: "/Applications/Bad\nInjection.app"),
            URL(fileURLWithPath: "/Applications/Bad\0Null.app")
        ]
        for url in forbidden {
            #expect(!safeOps.isAllowedAdminTrashPath(url), "Counterexample escaped I2: \(url.path)")
        }

        // Formal implication: ∀ url, isAllowedAdminTrashPath(url) ⟹ ¬isProtectedPath(url)
        for i in 0..<200 {
            let url: URL = switch rng.nextInt(4) {
            case 0: URL(fileURLWithPath: "/Applications/ThirdParty\(i).app")
            case 1: URL(fileURLWithPath: "/Library/LaunchAgents/com.vendor\(i).agent.plist")
            case 2: URL(fileURLWithPath: "/Library/LaunchDaemons/com.vendor\(i).daemon.plist")
            default: URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.vendor\(i).helper")
            }
            if safeOps.isAllowedAdminTrashPath(url) {
                #expect(!safeOps.isProtectedPath(url))
            }
        }
    }

    // MARK: - Invariant I3 & I15-A: Hardlink Deduplication across DiskScanner, DuplicateScanner & LargeFilesScanner

    @Test("Invariant I3 & I15-A: Hardlinks are counted ONCE by DiskScanner, NEVER fake duplicates, and NEVER duplicated in LargeFilesScanner")
    func testInvariant3And15HardlinkDeduplication() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoHardlink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file1 = dir.appendingPathComponent("original.bin")
        let hardlink = dir.appendingPathComponent("hardlink.bin")
        let independentCopy = dir.appendingPathComponent("real_copy.bin")

        let payload = Data(repeating: 0x5A, count: 160_000)
        try payload.write(to: file1)
        #expect(link(file1.path, hardlink.path) == 0)

        let singleSize = DiskScanner.itemSizeSync(at: file1)
        let dirWithHardlinkSize = DiskScanner.itemSizeSync(at: dir)
        #expect(dirWithHardlinkSize == singleSize, "Hardlink double-counted: dir=\(dirWithHardlinkSize), file=\(singleSize)")

        let noDup = await DuplicateScanner().scan(in: [dir], minFileSize: 1024)
        #expect(noDup.isEmpty)

        // Counterexample I15-A: LargeFilesScanner must report hardlink group ONCE (not twice!)
        let largeWithHardlink = await LargeFilesScanner().scanLargeAndOldFiles(in: dir, minSizeBytes: 100_000)
        #expect(largeWithHardlink.count == 1, "Hardlink double-reported in LargeFilesScanner")

        try payload.write(to: independentCopy)
        let realDups = await DuplicateScanner().scan(in: [dir], minFileSize: 1024)
        #expect(realDups.count == 1 && realDups[0].files.count == 2)
    }

    // MARK: - Invariant I4 & Bug #1 (+ Counterexample I4-B): Keep-One + Deterministic Idempotent Smart Selection

    @Test("Invariant I4 & Bug #1: 300 random selection/rescan sequences keep >= 1 copy and tie-break deterministically")
    func testInvariant4AndBug1SelectionStability() {
        var rng = SplitMix64(seed: 404)
        for _ in 0..<300 {
            let count = 2 + rng.nextInt(7)
            let sameDate = Date(timeIntervalSince1970: 1_700_000_000)
            let entries = (0..<count).map { i in
                DuplicateFileEntry(
                    url: URL(fileURLWithPath: "/tmp/f_\(count - i).dat"), size: 4096,
                    modifiedDate: rng.nextBool() ? sameDate : Date(timeIntervalSince1970: Double(1_700_000_000 + rng.nextInt(100_000))),
                    isSelectedForTrash: rng.nextBool()
                )
            }
            var group = DuplicateGroup(sha256: "abc", fileSize: 4096, files: entries)
            #expect(group.files.filter(\.isSelectedForTrash).count <= group.files.count - 1)

            for _ in 0..<25 {
                let targetID = rng.nextBool() ? group.files[rng.nextInt(group.files.count)].id : UUID()
                group.setSelected(fileID: targetID, isSelected: rng.nextBool())
                #expect(group.files.filter(\.isSelectedForTrash).count <= group.files.count - 1)
            }

            let keepNewest = rng.nextBool()
            group.applySmartSelection(keepNewest: keepNewest)
            let snapshot1 = group.files.map { ($0.url.path, $0.isSelectedForTrash) }
            group.applySmartSelection(keepNewest: keepNewest)
            let snapshot2 = group.files.map { ($0.url.path, $0.isSelectedForTrash) }
            #expect(snapshot1.elementsEqual(snapshot2, by: ==), "applySmartSelection must be strictly idempotent")
            #expect(group.files.filter(\.isSelectedForTrash).count == group.files.count - 1)
            #expect(group.files[0].isSelectedForTrash == false)
        }
    }

    // MARK: - Invariant I5: Exact Equivalence of 3-Stage Parallel DuplicateScanner vs Full SHA-256 Oracle

    @Test("Invariant I5: 3-stage parallel scanner (getattrlistbulk + 4KBx3 pread) matches Full-SHA256 oracle across adversarial byte diffs")
    func testInvariant5ThreeStageOracleEquivalence() async throws {
        var rng = SplitMix64(seed: 505)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoOracle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sizes = [0, 512, 32_768, 32_769, 65_536, 131_073, 200_000]
        var allFiles: [URL] = []

        for (sIdx, size) in sizes.enumerated() {
            let base = Data((0..<size).map { _ in UInt8(rng.next() & 0xFF) })
            let copies = 1 + rng.nextInt(3)
            for c in 0..<copies {
                let u = dir.appendingPathComponent("s\(sIdx)_c\(c).bin")
                try base.write(to: u); allFiles.append(u)
            }
            // Adversarial mutations: exact middle, right after 4KB head (4096), right before 4KB tail (size - 4097)
            for (tag, pos) in [("mid", size / 2), ("postHead", 4096), ("preTail", size - 4097)] where pos >= 0 && pos < size {
                var mutated = base; mutated[pos] ^= 0xFF
                let u = dir.appendingPathComponent("s\(sIdx)_\(tag).bin")
                try mutated.write(to: u); allFiles.append(u)
            }
        }

        var oracleBuckets: [String: Set<String>] = [:]
        for u in allFiles {
            let sz = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard sz >= 1 else { continue }
            if let digest = DuplicateScanner.fullSHA256(url: u) {
                oracleBuckets[digest, default: []].insert(u.standardizedFileURL.path)
            }
        }
        let oracleGroups = Set(oracleBuckets.values.filter { $0.count >= 2 })
        let scannerGroups = Set((await DuplicateScanner().scan(in: [dir], minFileSize: 1)).map { Set($0.files.map { $0.url.standardizedFileURL.path }) })
        #expect(scannerGroups == oracleGroups)
    }

    // MARK: - Invariant I6 (Counterexample I6-B): Dangling Symlink Existence & ReadOnly Selection Guard

    @Test("Invariant I6-B: Dangling symlinks are recognized via lstat (not itemNotFound) and read-only CleanItems can never start selected")
    func testInvariant6DanglingSymlinkAndReadOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoSymlink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let brokenLink = dir.appendingPathComponent("dangling.plist")
        try FileManager.default.createSymbolicLink(atPath: brokenLink.path, withDestinationPath: "/tmp/nonexistent-target-\(UUID().uuidString)")
        let res = SafeFileOperations().moveItemToTrash(at: brokenLink)
        // Regardless of sandbox Trash permission, a dangling symlink MUST NOT fail with "找不到項目"
        #expect(!(res.errorMessage?.contains("找不到項目") ?? false))
        if let trashed = res.trashedURL { try? FileManager.default.removeItem(at: trashed) }

        let ro = CleanItem(name: "Docker", url: dir, size: -50, category: .dockerInfo, isReadOnlyHint: true, isSelected: true)
        #expect(!ro.isSelected && ro.size == 0)
    }

    // MARK: - Invariant I7 & I17-A: ByteFormat Totality, Monotonicity & Rounding Carry Proof

    @Test("Invariant I7 & I17-A: ByteFormat is total, monotonic, never emits '1000 KB'/'100.0 KB'/'10.00 KB', and handles UInt64.max")
    func testInvariant7And17ByteFormatProof() {
        // Exact counterexamples that broke the old String(format:) implementation
        #expect(ByteFormat.string(from: Int64.min) == "0 B")
        #expect(ByteFormat.string(from: Int64(0)) == "0 B")
        #expect(ByteFormat.string(from: Int64(999)) == "999 B")
        #expect(ByteFormat.string(from: Int64(1_000)) == "1.00 KB")
        #expect(ByteFormat.string(from: Int64(9_994)) == "9.99 KB")
        #expect(ByteFormat.string(from: Int64(9_995)) == "10.0 KB")
        #expect(ByteFormat.string(from: Int64(99_949)) == "99.9 KB")
        #expect(ByteFormat.string(from: Int64(99_950)) == "100 KB")
        #expect(ByteFormat.string(from: Int64(999_499)) == "999 KB")
        #expect(ByteFormat.string(from: Int64(999_500)) == "1.00 MB")
        #expect(ByteFormat.string(from: Int64(999_999)) == "1.00 MB")
        #expect(ByteFormat.string(from: Int64.max) == "9.22 EB")
        #expect(ByteFormat.string(from: UInt64.max) == "18.4 EB")

        // Property: Monotonicity + no 4-digit rounding overflow across 2,000 random pairs
        func parseMagnitude(_ s: String) -> Double {
            let p = s.split(separator: " ")
            let mult: [String: Double] = ["B": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15, "EB": 1e18]
            return (Double(p[0]) ?? -1) * (mult[String(p[1])] ?? 0)
        }
        var rng = SplitMix64(seed: 777)
        for _ in 0..<2_000 {
            let a = Int64(bitPattern: rng.next() & 0x7FFF_FFFF_FFFF_FFFF)
            let b = Int64(bitPattern: rng.next() & 0x7FFF_FFFF_FFFF_FFFF)
            let (lo, hi) = a <= b ? (a, b) : (b, a)
            let sLo = ByteFormat.string(from: lo), sHi = ByteFormat.string(from: hi)
            #expect(!sLo.hasPrefix("1000 ") && !sLo.hasPrefix("100.0 ") && !sLo.hasPrefix("10.00 "), "Rounding overflow: \(lo) -> \(sLo)")
            #expect(parseMagnitude(sLo) <= parseMagnitude(sHi) * (1.0 + 1e-12), "Monotonicity violated: \(lo)(\(sLo)) > \(hi)(\(sHi))")
        }
    }

    // MARK: - Invariant I9: Overflow-Free Saturating Size Arithmetic

    @Test("Invariant I9: Saturating arithmetic in Models never overflows across 500 extreme Int64 inputs")
    func testInvariant9SaturatingModelArithmetic() {
        var rng = SplitMix64(seed: 909)
        let u = URL(fileURLWithPath: "/tmp/x")
        for _ in 0..<500 {
            let sz = Int64(bitPattern: rng.next())
            let files = (0..<4).map { DuplicateFileEntry(url: u.appendingPathComponent("\($0)"), size: sz, modifiedDate: Date(), isSelectedForTrash: true) }
            let g = DuplicateGroup(sha256: "x", fileSize: sz, files: files)
            #expect(g.reclaimableSize >= 0 && g.selectedSize >= 0)

            let rel = [AppRelatedFile(url: u, size: sz, kind: "k"), AppRelatedFile(url: u, size: .max, kind: "k")]
            let app = InstalledApp(name: "A", bundleIdentifier: nil, version: nil, appURL: u, appSize: sz, relatedFiles: rel)
            #expect(app.relatedSize >= 0 && app.totalSize >= 0 && app.selectedSize >= 0)

            let batch = CleanBatchResult(entries: [
                CleanOperationEntry(originalURL: u, trashedURL: nil, reclaimedBytes: sz, succeeded: true),
                CleanOperationEntry(originalURL: u, trashedURL: nil, reclaimedBytes: .max, succeeded: true)
            ])
            #expect(batch.totalReclaimedBytes >= 0 && batch.successCount == 2 && batch.failureCount == 0)
        }
    }

    // MARK: - Invariant I12 & Bugs #3, #4, #5 (+ Counterexample I12-B): BackgroundItemsScanner

    @Test("Bug #3, #4, #5 & Counterexample I12-B: .app boundary check, Homebrew advice, and BTM file:// + UID rewrite")
    func testInvariant12AndBugs345() throws {
        // Bug #3: direct sfltool resetbtm
        #expect(SafeFileOperations.btmResetCommandSpec() == CommandSpec(executable: "/usr/bin/sfltool", arguments: ["resetbtm"]))

        // Counterexample I12-B: `.app` substring inside non-bundle path MUST NOT trigger false orphan classification!
        var rng = SplitMix64(seed: 1212)
        let trickySuffixes = [".application-server", ".apple-helper", ".apparatus", ".app-daemon", ".apply"]
        for i in 0..<200 {
            let badPath = "/usr/local/bin/svc\(i)\(trickySuffixes[rng.nextInt(trickySuffixes.count)])"
            #expect(BackgroundItemsScanner.extractReferencedAppPath(from: badPath) == nil, "False .app match on \(badPath)")
            let goodBundle = "/Applications/App\(i).app"
            #expect(BackgroundItemsScanner.extractReferencedAppPath(from: "\(goodBundle)/Contents/MacOS/Bin") == goodBundle)
            #expect(BackgroundItemsScanner.extractReferencedAppPath(from: goodBundle) == goodBundle)
        }

        // Bug #4: 100 random Homebrew services
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoBrewProp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tools = ["php@7.0", "php@8.4", "mysql", "postgresql@16", "redis", "nginx", "httpd", "dnsmasq"]
        let emptyCat = InstalledAppCatalog(bundleIDToName: [:], appNameToDisplay: [:], appBundlePaths: [])
        for i in 0..<100 {
            let label = "homebrew.mxcl.\(tools[rng.nextInt(tools.count)])", running = rng.nextBool()
            let plist = dir.appendingPathComponent("\(label)_\(i).plist")
            (["Label": label, "ProgramArguments": ["/bin/sh"]] as NSDictionary).write(to: plist, atomically: true)
            let parsed = try #require(BackgroundItemsScanner.parseLaunchPlist(at: plist, scope: .userLaunchAgent, catalog: emptyCat, runningServices: running ? [label: 1000 + i] : [:]))
            #expect(parsed.status == .homebrewService && parsed.recommendation == (running ? .removableIfUnused : .safeToRemove))
        }

        // Bug #5 + file:// + trailing-slash homePath: 150 random UIDs
        for _ in 0..<150 {
            let uid = 501 + rng.nextInt(9000), home = "/Users/user\(uid)"
            let useFileURL = rng.nextBool()
            let trashURL = useFileURL ? "file:///Users/\(uid)/.Trash/Trashed%20App\(uid).app/" : "/Users/\(uid)/.Trash/Trashed App\(uid).app"
            let sample = """
            Records for UID \(uid) : TEST
             #1:
                             Name: Trashed App\(uid)
                             Type: app (0x2)
                              URL: \(trashURL)
                Bundle Identifier: com.test.trashed\(uid)
             #2:
                             Name: GhostApp\(uid)
                             Type: app (0x2)
                              URL: /Applications/Missing-App-\(uid).app
                Bundle Identifier: com.test.ghost\(uid)
             #3:
                             Name: ExistingSystem
                             Type: app (0x2)
                              URL: /System
                Bundle Identifier: com.test.existing\(uid)
            """
            let stale = BackgroundItemsScanner.parseStaleBTMOutput(sample, currentUID: uid, homePath: rng.nextBool() ? home + "/" : home)
            #expect(stale.count == 2)
            #expect(stale.contains { $0.reason == .appInTrash && $0.urlPath == "\(home)/.Trash/Trashed App\(uid).app" })
            #expect(stale.contains { $0.name == "GhostApp\(uid)" && $0.reason == .appDeleted })
        }
    }

    // MARK: - Invariant I13 & Bug #6 (+ Counterexamples I13-A/B/C): Process Safety, 128-bit Timebase & NaN/Overflow-Safe Parser

    @Test("Invariant I13 & Bug #6: Protected processes, 128-bit machTicksToNanos, and adversarial NaN/Inf/overflow parsePSOutput")
    func testInvariant13AndBug6ProcessSafety() {
        var rng = SplitMix64(seed: 666)
        let names = Array(ProcessOptimizerService.protectedProcessNames)
        let optimizer = ProcessOptimizerService()
        for _ in 0..<500 {
            let name = rng.randomCase(names[rng.nextInt(names.count)])
            let pid = Int32(200 + rng.nextInt(50_000))
            #expect(ProcessOptimizerService.isProtectedProcess(pid: pid, name: name, bundleIdentifier: nil))
            #expect(!optimizer.terminateCLIProcess(pid: pid, name: name, bundleIdentifier: nil, force: rng.nextBool()).succeeded)
        }
        for pid: Int32 in -5...100 { #expect(ProcessOptimizerService.isProtectedProcess(pid: pid, name: "anything", bundleIdentifier: nil)) }

        // Counterexample I13-A: Exact 128-bit Mach tick conversion never overflows even at UInt64.max
        #expect(ProcessOptimizerService.machTicksToNanos(0, numer: 125, denom: 3) == 0)
        #expect(ProcessOptimizerService.machTicksToNanos(3_000_000, numer: 125, denom: 3) == 125_000_000)
        #expect(ProcessOptimizerService.machTicksToNanos(UInt64.max, numer: 125, denom: 3) == UInt64.max)
        for _ in 0..<200 {
            let a = rng.next() >> 8, b = rng.next() >> 8
            let (lo, hi) = a <= b ? (a, b) : (b, a)
            #expect(ProcessOptimizerService.machTicksToNanos(lo, numer: 125, denom: 3) <= ProcessOptimizerService.machTicksToNanos(hi, numer: 125, denom: 3))
        }

        // Counterexamples I13-B & I13-C: NaN, Inf, negative CPU, Int64.max RSS, negative limit NEVER trap!
        let hostilePS = """
        201 nan 50000 bad_nan
        202 inf 50000 bad_inf
        203 -inf 50000 bad_neginf
        204 -15.5 10000 neg_cpu
        205 12.5 9223372036854775807 huge_rss
        206 88.2 20000 normal_hot
        """
        let snap = ProcessOptimizerService.parsePSOutput(hostilePS, limit: 5)
        #expect(snap.statsByPID[201] == nil && snap.statsByPID[202] == nil && snap.statsByPID[203] == nil)
        #expect(snap.statsByPID[204]?.cpu == 0)
        #expect(snap.statsByPID[205]?.memoryBytes == Int64.max)
        #expect(snap.topCPU.first?.pid == 206)
        #expect(ProcessOptimizerService.parsePSOutput(hostilePS, limit: -3).topMemory.isEmpty)
    }

    // MARK: - Invariant I14 & I15-B/C: SystemMetrics Conservation & LargeFiles Age Consistency

    @Test("Invariant I14 & I15: SystemMetrics conservation laws and LargeFileItem ageInDays matches max(mtime, atime)")
    func testInvariant14And15() async throws {
        let m = await SystemMonitorService().sampleMetrics()
        #expect(m.usedMemoryBytes + m.freeMemoryBytes == m.totalMemoryBytes)
        #expect(m.usedDiskBytes + m.availableDiskBytes == m.totalDiskBytes)
        #expect((0.0...1.0).contains(m.memoryUsageRatio) && (0.0...1.0).contains(m.diskUsageRatio))
        #expect((0.0...100.0).contains(m.cpuUsagePercent))

        // Counterexample I15-C: file modified today with stale 200-day-old atime MUST report ageInDays == 0
        let now = Date(), old = now.addingTimeInterval(-200 * 86_400)
        let item = LargeFileItem(url: URL(fileURLWithPath: "/tmp/a.mov"), name: "a.mov", size: 100, modifiedDate: now, lastAccessedDate: old, fileExtension: "mov")
        #expect(item.ageInDays == 0)
        // Counterexample I15-B: maxResults <= 0 never traps
        let empty = await LargeFilesScanner().scanLargeAndOldFiles(in: FileManager.default.temporaryDirectory, minSizeBytes: 1, maxResults: -5)
        #expect(empty.isEmpty)
    }

    // MARK: - Invariant I16 (+ Counterexample I16-A): DefaultAppsService Normalization & Safety

    @Test("Invariant I16: DefaultAppsService normalizes ASCII extensions idempotently, rejects punctuation-only/non-ASCII/injection")
    func testInvariant16DefaultAppsService() async {
        for (raw, expected) in [("  .JSON ", "json"), ("...Md", "md"), ("c++", "c++"), ("7z", "7z"), ("tar_gz", "tar_gz")] {
            let norm = DefaultAppsService.normalizeExtension(raw)
            #expect(norm == expected)
            #expect(norm.flatMap(DefaultAppsService.normalizeExtension) == norm) // idempotence
        }
        for bad in ["", "...", "---", "+++", "___", "檔案", "١٢٣", "../etc/passwd", "txt;rm -rf", String(repeating: "a", count: 30)] {
            #expect(DefaultAppsService.normalizeExtension(bad) == nil, "Invalid extension accepted: \(bad)")
        }
        let svc = DefaultAppsService()
        let associations = await svc.scanAssociations(customExtensions: ["toml"])
        #expect(associations.count >= 35)
        #expect(associations.contains { $0.fileExtension == "toml" && $0.group == .custom })
        if NSWorkspace.shared.urlForApplication(toOpen: .pdf) != nil {
            #expect(associations.first { $0.fileExtension == "pdf" }?.defaultAppURL != nil)
        }
        let badRes = await svc.setDefaultApplication(URL(fileURLWithPath: "/etc/hosts"), forExtension: "txt")
        #expect(!badRes.succeeded)
    }

    // MARK: - Live Measured Performance Benchmarks (Before vs After)

    @Test("Benchmark: Real measured speedups for ByteFormat, LUT Hex, Static ProtectedPath, getattrlistbulk DiskScanner & libproc")
    func testMeasuredPerformanceBenchmarks() async throws {
        // 1. ByteFormat (20,000 calls): ByteCountFormatter vs Pure-Integer Stack-Buffer ByteFormat
        let b1 = DispatchTime.now().uptimeNanoseconds
        for i: Int64 in 0..<20_000 { let f = ByteCountFormatter(); f.allowedUnits = [.useAll]; f.countStyle = .file; _ = f.string(fromByteCount: i * 12_345) }
        let oldByteNs = DispatchTime.now().uptimeNanoseconds - b1
        let b2 = DispatchTime.now().uptimeNanoseconds
        for i: Int64 in 0..<20_000 { _ = ByteFormat.string(from: i * 12_345) }
        let newByteNs = max(1, DispatchTime.now().uptimeNanoseconds - b2)
        let byteSpeedup = Double(oldByteNs) / Double(newByteNs)

        // 2. SHA-256 Hex Encoding (10,000 digests): String(format:) vs Zero-Alloc LUT
        let sampleDigest = SHA256.hash(data: Data("PikaRacoBenchmark".utf8))
        let h1 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<10_000 { _ = sampleDigest.map { String(format: "%02x", $0) }.joined() }
        let oldHexNs = DispatchTime.now().uptimeNanoseconds - h1
        let h2 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<10_000 { _ = DuplicateScanner.hexString(sampleDigest) }
        let newHexNs = max(1, DispatchTime.now().uptimeNanoseconds - h2)
        let hexSpeedup = Double(oldHexNs) / Double(newHexNs)

        // 3. DiskScanner (1,800 files across 12 subdirs): Serial FileManager.enumerator vs Parallel getattrlistbulk
        let benchRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoBench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: benchRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: benchRoot) }
        var subdirs: [URL] = []
        let tiny = Data(repeating: 0x11, count: 128)
        for d in 0..<12 {
            let sub = benchRoot.appendingPathComponent("dir_\(d)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            subdirs.append(sub)
            for f in 0..<150 { try tiny.write(to: sub.appendingPathComponent("f_\(f).tmp")) }
        }
        func legacyFileManagerSize(_ dirs: [URL]) -> Int64 {
            var total: Int64 = 0
            for sub in dirs {
                if let e = FileManager.default.enumerator(at: sub, includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey]) {
                    for case let u as URL in e { if let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey]), v.isRegularFile == true { total += Int64(v.totalFileAllocatedSize ?? 0) } }
                }
            }
            return total
        }
        let fm1 = DispatchTime.now().uptimeNanoseconds
        let oldTotal = legacyFileManagerSize(subdirs)
        let oldDiskNs = DispatchTime.now().uptimeNanoseconds - fm1
        let gb1 = DispatchTime.now().uptimeNanoseconds
        let newTotal = DiskScanner.parallelSizes(for: subdirs).reduce(0, +)
        let newDiskNs = max(1, DispatchTime.now().uptimeNanoseconds - gb1)
        let diskSpeedup = Double(oldDiskNs) / Double(newDiskNs)

        // 4. ProcessSampler: /bin/ps vs kernel-filtered PROC_UID_ONLY libproc
        let ps1 = DispatchTime.now().uptimeNanoseconds
        var psSucceeded = true
        for _ in 0..<5 {
            let r = ShellRunner.run(CommandSpec(executable: "/bin/ps", arguments: ["-Aceo", "pid=,pcpu=,rss=,comm="]))
            if r.status != 0 || r.stdout.isEmpty { psSucceeded = false }
        }
        let oldPsNs = DispatchTime.now().uptimeNanoseconds - ps1
        let optimizer = ProcessOptimizerService()
        let lp1 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<5 { _ = await optimizer.sampleProcesses(limit: 12) }
        let newLpNs = max(1, DispatchTime.now().uptimeNanoseconds - lp1)
        let procSpeedup = Double(oldPsNs) / Double(newLpNs)

        print(String(format: "[BENCH] ByteFormat (pure int vs ByteCountFormatter): %.1fx faster (%.2fms -> %.2fms)", byteSpeedup, Double(oldByteNs)/1e6, Double(newByteNs)/1e6))
        print(String(format: "[BENCH] SHA256 Hex (LUT vs String(format:)): %.1fx faster (%.2fms -> %.2fms)", hexSpeedup, Double(oldHexNs)/1e6, Double(newHexNs)/1e6))
        print(String(format: "[BENCH] DiskScanner (parallel getattrlistbulk vs FileManager, 1800 files): %.1fx faster (%.2fms -> %.2fms)", diskSpeedup, Double(oldDiskNs)/1e6, Double(newDiskNs)/1e6))
        print(String(format: "[BENCH] ProcessSampler (PROC_UID_ONLY libproc): %.2fms/sample (vs /bin/ps %.2fms, %.1fx, psOK=%@)", Double(newLpNs)/5e6, Double(oldPsNs)/5e6, procSpeedup, psSucceeded ? "yes" : "sandbox-blocked"))

        #expect(newTotal == oldTotal)
        #expect(byteSpeedup > 15.0)
        #expect(hexSpeedup > 15.0)
        #expect(diskSpeedup > 3.0)
        if psSucceeded { #expect(procSpeedup > 5.0) }
    }
}
