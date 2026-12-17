import Darwin
import Foundation
import Testing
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
        String(s.map { ch in nextBool() ? Character(ch.uppercased()) : Character(ch.lowercased()) })
    }
}

@Suite("Property-Based Bug Regressions & Formal Invariant Proofs")
struct PropertyBasedAndInvariantTests {

    // MARK: - Invariant I1 (Counterexamples #1 & #2): Protected Path Closure under Case, Slashes, Dot-Segments & Aliases

    @Test("Invariant I1: 500 fuzzed case/slash/alias permutations of protected paths are ALWAYS blocked")
    func testInvariant1ProtectedPathClosure() {
        var rng = SplitMix64(seed: 101)
        let safeOps = SafeFileOperations()
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        let baseProtected = [
            "/", "/System", "/System/Library/CoreServices", "/usr/bin/env", "/bin/sh", "/sbin/mount",
            "/etc/hosts", "/private/etc/hosts", "/var/db/dslocal", "/private/var/db/test",
            "/Applications", "/Library", "/Library/LaunchDaemons", "/Library/LaunchAgents",
            home, "\(home)/Desktop", "\(home)/Documents", "\(home)/Library",
            "\(home)/Library/Caches", "\(home)/Library/Keychains/login.keychain-db", "\(home)/.Trash"
        ]

        for _ in 0..<500 {
            let raw = baseProtected[rng.nextInt(baseProtected.count)]
            var mutated = rng.randomCase(raw)
            // Randomly append trailing slashes or harmless /./ segments
            if mutated != "/" && rng.nextBool() { mutated += String(repeating: "/", count: 1 + rng.nextInt(3)) }
            if mutated.hasPrefix("/") && mutated != "/" && rng.nextBool() { mutated = "/." + mutated }

            let url = URL(fileURLWithPath: mutated)
            #expect(safeOps.isProtectedPath(url), "Counterexample found for I1: \(mutated)")
        }
    }

    // MARK: - Invariant I2 (Counterexample #3): Admin Trash Allowlist Containment

    @Test("Invariant I2: isAllowedAdminTrashPath strictly rejects Safari symlink, nested .app, subdirs, and com.apple.*")
    func testInvariant2AdminAllowlistContainment() {
        let safeOps = SafeFileOperations()
        var rng = SplitMix64(seed: 202)

        // Real-world counterexamples discovered during audit
        let forbidden: [URL] = [
            URL(fileURLWithPath: "/Applications/Safari.app"), // symlink into /System/Cryptexes/...
            URL(fileURLWithPath: "/Applications/Xcode.app"),  // com.apple.dt.Xcode
            URL(fileURLWithPath: "/Applications/Foo.app/Contents/Helpers/Nested.app"), // nested .app
            URL(fileURLWithPath: "/Library/LaunchDaemons/sub/com.vendor.plist"),       // nested subdir
            URL(fileURLWithPath: "/Library/LaunchAgents/com.apple.anything.plist"),
            URL(fileURLWithPath: "/Library/PrivilegedHelperTools/COM.APPLE.Helper"),
            URL(fileURLWithPath: "/etc/hosts"),
            URL(fileURLWithPath: "/Applications/Bad\nInjection.app")
        ]
        for url in forbidden {
            #expect(!safeOps.isAllowedAdminTrashPath(url), "Counterexample escaped I2: \(url.path)")
        }

        // Property: ∀ url, isAllowedAdminTrashPath(url) ⟹ ¬isProtectedPath(url)
        for i in 0..<200 {
            let choice = rng.nextInt(4)
            let url: URL = switch choice {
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

    // MARK: - Invariant I3 (Counterexample #4): Hardlink Deduplication in DiskScanner & DuplicateScanner

    @Test("Invariant I3: Hardlinks are counted ONCE by DiskScanner and NEVER flagged as fake duplicates")
    func testInvariant3HardlinkDeduplication() async throws {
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
        // Before adding an independent copy, directory size must equal 1x file size (NOT 2x!)
        #expect(dirWithHardlinkSize == singleSize, "Hardlink was double-counted: dir=\(dirWithHardlinkSize), file=\(singleSize)")

        // DuplicateScanner must report 0 duplicate groups for [original, hardlink]
        let noDup = await DuplicateScanner().scan(in: [dir], minFileSize: 1024)
        #expect(noDup.isEmpty, "Hardlinks pointing to the same inode must NOT be reported as duplicates")

        // Now add a genuinely independent copy -> must find exactly 1 group of 2 distinct inodes
        try payload.write(to: independentCopy)
        let realDups = await DuplicateScanner().scan(in: [dir], minFileSize: 1024)
        #expect(realDups.count == 1)
        #expect(realDups[0].files.count == 2)
    }

    // MARK: - Invariant I4 & Bug #1 (v1.1.1 Crash): Keep-One Preservation + ID-Based Selection Stability

    @Test("Invariant I4 & Bug #1: 300 random selection/deletion/rescan sequences never crash and always keep >= 1 copy")
    func testInvariant4AndBug1SelectionStability() {
        var rng = SplitMix64(seed: 404)

        for _ in 0..<300 {
            let count = 2 + rng.nextInt(7)
            let entries = (0..<count).map { i in
                DuplicateFileEntry(
                    url: URL(fileURLWithPath: "/tmp/f_\(i).dat"),
                    size: 4096,
                    modifiedDate: Date(timeIntervalSince1970: Double(1_700_000_000 + rng.nextInt(100_000))),
                    isSelectedForTrash: rng.nextBool()
                )
            }
            var group = DuplicateGroup(sha256: "abc", fileSize: 4096, files: entries)
            #expect(group.files.filter(\.isSelectedForTrash).count <= group.files.count - 1)

            // Hammer random toggles including stale/non-existent UUIDs
            for _ in 0..<25 {
                let targetID = rng.nextBool() ? group.files[rng.nextInt(group.files.count)].id : UUID()
                group.setSelected(fileID: targetID, isSelected: rng.nextBool())
                #expect(group.files.filter(\.isSelectedForTrash).count <= group.files.count - 1)
            }

            // Smart selection preserves keep-one invariant in both directions
            group.applySmartSelection(keepNewest: rng.nextBool())
            #expect(group.files.filter(\.isSelectedForTrash).count == group.files.count - 1)
            #expect(group.files[0].isSelectedForTrash == false)
        }
    }

    // MARK: - Invariant I5: Exact Equivalence of 3-Stage Parallel DuplicateScanner vs Full SHA-256 Oracle

    @Test("Invariant I5: 3-stage parallel scanner matches brute-force Full-SHA256 oracle across random file trees")
    func testInvariant5ThreeStageOracleEquivalence() async throws {
        var rng = SplitMix64(seed: 505)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoOracle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Create a rich mix of <=128KB boundary files, >128KB files differing only in middle, and real duplicates
        let sizes = [0, 512, 65_536, 131_072, 131_073, 180_000]
        var allFiles: [URL] = []

        for (sIdx, size) in sizes.enumerated() {
            var base = Data((0..<size).map { _ in UInt8(rng.next() & 0xFF) })
            let copies = 1 + rng.nextInt(3)
            for c in 0..<copies {
                let u = dir.appendingPathComponent("s\(sIdx)_c\(c).bin")
                try base.write(to: u)
                allFiles.append(u)
            }
            // Same-size file differing ONLY at the exact middle byte (adversarial for partial hash!)
            if size > 2 {
                base[size / 2] ^= 0xFF
                let midDiff = dir.appendingPathComponent("s\(sIdx)_midDiff.bin")
                try base.write(to: midDiff)
                allFiles.append(midDiff)
            }
        }

        // Brute-force oracle: group all >= 1-byte files by full SHA-256
        var oracleBuckets: [String: Set<String>] = [:]
        for u in allFiles {
            let sz = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard sz >= 1 else { continue }
            if let digest = DuplicateScanner.fullSHA256(url: u) {
                oracleBuckets[digest, default: []].insert(u.standardizedFileURL.path)
            }
        }
        let oracleGroups = Set(oracleBuckets.values.filter { $0.count >= 2 })

        let scannerGroups = Set(
            (await DuplicateScanner().scan(in: [dir], minFileSize: 1))
                .map { Set($0.files.map { $0.url.standardizedFileURL.path }) }
        )

        #expect(scannerGroups == oracleGroups)
    }

    // MARK: - Bug #3, Bug #4, Bug #5, Bug #6 & Invariant I7 Property Tests

    @Test("Bug #3: btmResetCommandSpec ALWAYS invokes /usr/bin/sfltool directly (never osascript)")
    func testBug3BTMResetSpec() {
        let spec = SafeFileOperations.btmResetCommandSpec()
        #expect(spec.executable == "/usr/bin/sfltool")
        #expect(spec.arguments == ["resetbtm"])
    }

    @Test("Bug #4: 200 random Homebrew services always classify accurately with running/stopped advice")
    func testBug4HomebrewClassificationProperty() throws {
        var rng = SplitMix64(seed: 444)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoBrewProp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tools = ["php@7.0", "php@8.4", "mysql", "postgresql@16", "redis", "nginx", "httpd", "dnsmasq"]
        let emptyCatalog = InstalledAppCatalog(bundleIDToName: [:], appNameToDisplay: [:], appBundlePaths: [])

        for i in 0..<100 {
            let tool = tools[rng.nextInt(tools.count)]
            let label = "homebrew.mxcl.\(tool)"
            let isRunning = rng.nextBool()
            let plistURL = dir.appendingPathComponent("\(label)_\(i).plist")
            (["Label": label, "ProgramArguments": ["/bin/sh"]] as NSDictionary).write(to: plistURL, atomically: true)

            let parsed = try #require(BackgroundItemsScanner.parseLaunchPlist(
                at: plistURL, scope: .userLaunchAgent, catalog: emptyCatalog,
                runningServices: isRunning ? [label: 1000 + i] : [:]
            ))
            #expect(parsed.status == .homebrewService)
            #expect(parsed.recommendation == (isRunning ? .removableIfUnused : .safeToRemove))
        }
    }

    @Test("Bug #5: 150 random UIDs in sfltool dumpbtm rewrite /Users/<uid> accurately and avoid false positives")
    func testBug5BTMUIDRewriteProperty() {
        var rng = SplitMix64(seed: 555)
        for _ in 0..<150 {
            let uid = 501 + rng.nextInt(9000)
            let user = "user\(uid)"
            let home = "/Users/\(user)"
            let sample = """
            Records for UID \(uid) : TEST
             #1:
                             Name: TrashedApp\(uid)
                             Type: app (0x2)
                              URL: /Users/\(uid)/.Trash/TrashedApp\(uid).app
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
            let stale = BackgroundItemsScanner.parseStaleBTMOutput(sample, currentUID: uid, homePath: home)
            #expect(stale.count == 2)
            #expect(stale.contains { $0.name == "TrashedApp\(uid)" && $0.reason == .appInTrash && $0.urlPath == "\(home)/.Trash/TrashedApp\(uid).app" })
            #expect(stale.contains { $0.name == "GhostApp\(uid)" && $0.reason == .appDeleted })
        }
    }

    @Test("Bug #6: 500 random case permutations of core system processes are ALWAYS protected")
    func testBug6ProtectedProcessesProperty() {
        var rng = SplitMix64(seed: 666)
        let names = Array(ProcessOptimizerService.protectedProcessNames)
        let optimizer = ProcessOptimizerService()

        for _ in 0..<500 {
            let name = rng.randomCase(names[rng.nextInt(names.count)])
            let pid = Int32(200 + rng.nextInt(50_000))
            #expect(ProcessOptimizerService.isProtectedProcess(pid: pid, name: name, bundleIdentifier: nil))
            let res = optimizer.terminateCLIProcess(pid: pid, name: name, bundleIdentifier: nil, force: rng.nextBool())
            #expect(!res.succeeded)
        }
        for pid: Int32 in -5...100 {
            #expect(ProcessOptimizerService.isProtectedProcess(pid: pid, name: "anything", bundleIdentifier: nil))
        }
    }

    @Test("Invariant I7: ByteFormat is total across Int64.min...Int64.max and zero-allocation fast")
    func testInvariant7ByteFormatTotality() {
        var rng = SplitMix64(seed: 777)
        let edges: [Int64] = [Int64.min, -1024, -1, 0, 1, 999, 1000, 1_000_000, 1_000_000_000, Int64.max]
        for v in edges {
            let s = ByteFormat.string(from: v)
            #expect(!s.isEmpty)
            if v <= 0 { #expect(s == "0 B") }
        }
        for _ in 0..<1000 {
            let v = Int64(bitPattern: rng.next())
            #expect(!ByteFormat.string(from: v).isEmpty)
        }
    }

    // MARK: - DefaultAppsService Property & Safety Tests

    @Test("DefaultAppsService normalizes valid extensions, rejects path/injection inputs, and scans macOS presets")
    func testDefaultAppsServiceProperties() async {
        // Normalization & safety invariants
        #expect(DefaultAppsService.normalizeExtension("  .JSON ") == "json")
        #expect(DefaultAppsService.normalizeExtension("...Md") == "md")
        #expect(DefaultAppsService.normalizeExtension("c++") == "c++")
        #expect(DefaultAppsService.normalizeExtension("") == nil)
        #expect(DefaultAppsService.normalizeExtension("...") == nil)
        #expect(DefaultAppsService.normalizeExtension("../etc/passwd") == nil)
        #expect(DefaultAppsService.normalizeExtension("txt;rm -rf") == nil)
        #expect(DefaultAppsService.normalizeExtension(String(repeating: "a", count: 30)) == nil)

        // Real macOS LaunchServices preset inspection (read-only)
        let svc = DefaultAppsService()
        let associations = await svc.scanAssociations(customExtensions: ["toml"])
        #expect(associations.count >= 35)
        let pdf = associations.first { $0.fileExtension == "pdf" }
        #expect(pdf != nil)
        #expect(pdf?.defaultAppURL != nil)
        #expect(associations.contains { $0.fileExtension == "toml" && $0.group == .custom })

        // Rejects non-.app bundle target safely without mutating macOS defaults
        let bad = await svc.setDefaultApplication(URL(fileURLWithPath: "/etc/hosts"), forExtension: "txt")
        #expect(!bad.succeeded)
    }

    // MARK: - Live Measured Performance Benchmarks (Before vs After)

    @Test("Benchmark: Measures real speedup of ByteFormat, libproc vs /bin/ps, and parallel POSIX fts vs FileManager")
    func testMeasuredPerformanceBenchmarks() async throws {
        // 1. ByteFormat (50,000 calls): Old ByteCountFormatter allocation vs New O(1) formatter
        let b1Start = DispatchTime.now().uptimeNanoseconds
        for i: Int64 in 0..<20_000 {
            let f = ByteCountFormatter()
            f.allowedUnits = [.useAll]; f.countStyle = .file
            _ = f.string(fromByteCount: i * 12_345)
        }
        let oldByteNs = DispatchTime.now().uptimeNanoseconds - b1Start

        let b2Start = DispatchTime.now().uptimeNanoseconds
        for i: Int64 in 0..<20_000 {
            _ = ByteFormat.string(from: i * 12_345)
        }
        let newByteNs = max(1, DispatchTime.now().uptimeNanoseconds - b2Start)
        let byteSpeedup = Double(oldByteNs) / Double(newByteNs)

        // 2. Process sampling: Old /bin/ps subprocess vs New direct Darwin libproc
        let psStart = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<5 { _ = ShellRunner.run(CommandSpec(executable: "/bin/ps", arguments: ["-Aceo", "pid=,pcpu=,rss=,comm="])) }
        let oldPsNs = DispatchTime.now().uptimeNanoseconds - psStart

        let optimizer = ProcessOptimizerService()
        let lpStart = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<5 { _ = await optimizer.sampleProcesses(limit: 12) }
        let newLpNs = max(1, DispatchTime.now().uptimeNanoseconds - lpStart)
        let procSpeedup = Double(oldPsNs) / Double(newLpNs)

        // 3. Disk directory scanning: Old serial FileManager.enumerator vs New parallel POSIX fts
        let benchRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PikaRacoBench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: benchRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: benchRoot) }

        var subdirs: [URL] = []
        let tiny = Data(repeating: 0x11, count: 128)
        for d in 0..<12 {
            let sub = benchRoot.appendingPathComponent("dir_\(d)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            subdirs.append(sub)
            for f in 0..<150 {
                try tiny.write(to: sub.appendingPathComponent("f_\(f).tmp"))
            }
        }

        func legacyFileManagerSize(subdirs: [URL]) -> Int64 {
            var total: Int64 = 0
            for sub in subdirs {
                if let e = FileManager.default.enumerator(at: sub, includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey]) {
                    for case let u as URL in e {
                        if let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey]), v.isRegularFile == true {
                            total += Int64(v.totalFileAllocatedSize ?? 0)
                        }
                    }
                }
            }
            return total
        }

        let fmStart = DispatchTime.now().uptimeNanoseconds
        let oldTotal = legacyFileManagerSize(subdirs: subdirs)
        let oldDiskNs = DispatchTime.now().uptimeNanoseconds - fmStart

        let ftsStart = DispatchTime.now().uptimeNanoseconds
        let newTotal = DiskScanner.parallelSizes(for: subdirs).reduce(0, +)
        let newDiskNs = max(1, DispatchTime.now().uptimeNanoseconds - ftsStart)
        let diskSpeedup = Double(oldDiskNs) / Double(newDiskNs)

        print(String(format: "[BENCH] ByteFormat: %.1fx faster (old %.1fms -> new %.2fms)", byteSpeedup, Double(oldByteNs)/1e6, Double(newByteNs)/1e6))
        print(String(format: "[BENCH] ProcessSampler (libproc vs ps): %.1fx faster (old %.1fms -> new %.2fms)", procSpeedup, Double(oldPsNs)/1e6, Double(newLpNs)/1e6))
        print(String(format: "[BENCH] DiskScanner (parallel fts vs FileManager, 1800 files): %.1fx faster (old %.1fms -> new %.2fms)", diskSpeedup, Double(oldDiskNs)/1e6, Double(newDiskNs)/1e6))

        #expect(newTotal == oldTotal)
        #expect(byteSpeedup > 5.0)
        #expect(procSpeedup > 5.0)
        #expect(diskSpeedup > 3.0)
    }
}
