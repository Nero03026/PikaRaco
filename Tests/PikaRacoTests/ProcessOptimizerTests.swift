import Foundation
import Testing
@testable import PikaRacoCore

@Suite("ProcessOptimizerService Tests")
struct ProcessOptimizerTests {
    @Test("Parses ps output, sorts Top Memory and Top CPU, and protects core macOS processes")
    func testParsePSOutput() {
        let sample = """
          1   0.1  12000 launchd
        145   2.5 512000 WindowServer
        500  95.4 819200 Google Chrome Helper
        501   1.2 1048576 Electron
        502   0.0    500 tiny_idle_helper
        """

        let apps: [Int32: RunningAppMetadata] = [
            501: RunningAppMetadata(pid: 501, localizedName: "Visual Studio Code", bundleIdentifier: "com.microsoft.VSCode", bundlePath: "/Applications/Visual Studio Code.app")
        ]

        let snapshot = ProcessOptimizerService.parsePSOutput(sample, runningApps: apps, limit: 10)

        #expect(snapshot.topMemory.first?.pid == 501)
        #expect(snapshot.topMemory.first?.name == "Visual Studio Code")
        #expect(snapshot.topMemory.first?.isProtectedSystemProcess == false)

        #expect(snapshot.topCPU.first?.pid == 500)
        #expect(snapshot.topCPU.first?.isHighCPU == true)
        #expect(snapshot.topCPU.first?.isProtectedSystemProcess == false)

        let windowServer = snapshot.topMemory.first { $0.pid == 145 }
        #expect(windowServer?.isProtectedSystemProcess == true)

        let launchd = snapshot.topMemory.first { $0.pid == 1 }
        #expect(launchd?.isProtectedSystemProcess == true)

        // Ensure tiny idle process is still captured in statsByPID for background service lookups
        #expect(snapshot.statsByPID[502]?.memoryBytes == Int64(500 * 1024))
    }

    @Test("Protected process check blocks kernel, Finder, WindowServer, and PikaRaco")
    func testProtectedProcessSafeguards() {
        #expect(ProcessOptimizerService.isProtectedProcess(pid: 1, name: "launchd", bundleIdentifier: nil))
        #expect(ProcessOptimizerService.isProtectedProcess(pid: 200, name: "WindowServer", bundleIdentifier: nil))
        #expect(ProcessOptimizerService.isProtectedProcess(pid: 400, name: "PikaRaco", bundleIdentifier: "com.pikaraco.cleaner"))
        #expect(ProcessOptimizerService.isProtectedProcess(pid: 401, name: "Finder", bundleIdentifier: "com.apple.finder"))
        #expect(!ProcessOptimizerService.isProtectedProcess(pid: 9999, name: "node", bundleIdentifier: nil))
    }

    @Test("SystemMonitorService returns valid memory pressure level")
    func testMemoryPressureAndSwap() async {
        let monitor = SystemMonitorService()
        let metrics = await monitor.sampleMetrics()
        #expect(metrics.totalMemoryBytes > 0)
        #expect([MemoryPressureLevel.normal, .warning, .critical].contains(metrics.memoryPressure))
    }
}
