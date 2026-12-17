import Foundation
import Testing
@testable import PikaRacoCore

@Suite("BackgroundItemsScanner & Admin Safety Tests")
struct BackgroundItemsScannerTests {
    @Test("Classifies missing .app bundle and missing executable as orphaned")
    func testOrphanDetection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PikaRacoBgTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let catalog = InstalledAppCatalog(
            bundleIDToName: ["com.example.installedapp": "InstalledApp"],
            appNameToDisplay: ["installedapp": "InstalledApp"],
            appBundlePaths: ["/Applications/InstalledApp.app"]
        )

        // 1. Plist referencing a deleted .app bundle
        let removedAppPlist = tempDir.appendingPathComponent("com.old.deletedapp.agent.plist")
        let removedDict: NSDictionary = [
            "Label": "com.old.deletedapp.agent",
            "ProgramArguments": ["/Applications/DeletedApp.app/Contents/MacOS/DeletedAgent"],
            "RunAtLoad": true
        ]
        removedDict.write(to: removedAppPlist, atomically: true)

        let parsedRemoved = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: removedAppPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: [:]
        ))
        #expect(parsedRemoved.status == .orphanedAppRemoved)
        #expect(parsedRemoved.status.isNotInstalledApp)
        #expect(parsedRemoved.isSelected)

        // 2. Plist referencing a missing standalone executable
        let missingBinPlist = tempDir.appendingPathComponent("com.ghost.daemon.plist")
        let missingDict: NSDictionary = [
            "Label": "com.ghost.daemon",
            "Program": "/usr/local/bin/nonexistent-pikaraco-test-binary-12345"
        ]
        missingDict.write(to: missingBinPlist, atomically: true)

        let parsedMissing = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: missingBinPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: [:]
        ))
        #expect(parsedMissing.status == .orphanedMissingExecutable)
        #expect(!parsedMissing.executableExists)
        #expect(parsedMissing.isSelected)

        // 3. Plist belonging to an installed app (AssociatedBundleIdentifiers match)
        let installedPlist = tempDir.appendingPathComponent("com.example.installedapp.helper.plist")
        let installedDict: NSDictionary = [
            "Label": "com.example.installedapp.helper",
            "Program": "/bin/sh",
            "AssociatedBundleIdentifiers": ["com.example.installedapp"]
        ]
        installedDict.write(to: installedPlist, atomically: true)

        let parsedInstalled = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: installedPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: ["com.example.installedapp.helper": 4321]
        ))
        #expect(parsedInstalled.status == .installedApp)
        #expect(parsedInstalled.matchedAppName == "InstalledApp")
        #expect(parsedInstalled.isRunning)
        #expect(parsedInstalled.pid == 4321)
        #expect(!parsedInstalled.isSelected)

        // 4. Existing binary that does NOT match any installed app -> unmatchedBackground
        let unmatchedPlist = tempDir.appendingPathComponent("com.mystery.tool.plist")
        let unmatchedDict: NSDictionary = [
            "Label": "com.mystery.tool",
            "Program": "/bin/sh"
        ]
        unmatchedDict.write(to: unmatchedPlist, atomically: true)

        let parsedUnmatched = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: unmatchedPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: [:]
        ))
        #expect(parsedUnmatched.status == .unmatchedBackground)
        #expect(parsedUnmatched.status.isNotInstalledApp)
        #expect(!parsedUnmatched.isSelected)
    }

    @Test("Admin trash fallback strictly allows only third-party /Applications/*.app and /Library/Launch* items")
    func testAdminTrashAllowlist() {
        let safeOps = SafeFileOperations()

        // Allowed
        #expect(safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Applications/Zoom.app")))
        #expect(safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Library/LaunchAgents/com.vendor.agent.plist")))
        #expect(safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Library/LaunchDaemons/com.vendor.daemon.plist")))
        #expect(safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.vendor.helper")))

        // Strictly blocked
        #expect(!safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Applications")))
        #expect(!safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Library/LaunchAgents")))
        #expect(!safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/Library/LaunchDaemons/com.apple.system.plist")))
        #expect(!safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/System/Applications/Safari.app")))
        #expect(!safeOps.isAllowedAdminTrashPath(URL(fileURLWithPath: "/etc/hosts")))
    }

    @Test("Identifies Homebrew services and OpenVPN Connect with clear removal advice")
    func testHomebrewAndOpenVPNAdvice() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PikaRacoAdviceTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let catalog = InstalledAppCatalog(
            bundleIDToName: ["org.openvpn.connect.app": "OpenVPN Connect"],
            appNameToDisplay: ["openvpn connect": "OpenVPN Connect"],
            appBundlePaths: ["/Applications/OpenVPN Connect/OpenVPN Connect.app"]
        )

        // Stopped Homebrew php@7.0 -> safeToRemove
        let phpPlist = tempDir.appendingPathComponent("homebrew.mxcl.php@7.0.plist")
        let phpDict: NSDictionary = [
            "Label": "homebrew.mxcl.php@7.0",
            "ProgramArguments": ["/bin/sh"]
        ]
        phpDict.write(to: phpPlist, atomically: true)

        let parsedPhp = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: phpPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: [:]
        ))
        #expect(parsedPhp.status == .homebrewService)
        #expect(parsedPhp.recommendation == .safeToRemove)
        #expect(parsedPhp.friendlyName.contains("php@7.0"))

        // Running Homebrew mysql -> removableIfUnused
        let mysqlPlist = tempDir.appendingPathComponent("homebrew.mxcl.mysql.plist")
        let mysqlDict: NSDictionary = [
            "Label": "homebrew.mxcl.mysql",
            "ProgramArguments": ["/bin/sh"]
        ]
        mysqlDict.write(to: mysqlPlist, atomically: true)

        let parsedMysql = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: mysqlPlist,
            scope: .userLaunchAgent,
            catalog: catalog,
            runningServices: ["homebrew.mxcl.mysql": 9999]
        ))
        #expect(parsedMysql.status == .homebrewService)
        #expect(parsedMysql.recommendation == .removableIfUnused)
        #expect(parsedMysql.isRunning)

        // OpenVPN Connect daemon -> matched to OpenVPN Connect & keepRecommended
        let vpnPlist = tempDir.appendingPathComponent("org.openvpn.client.plist")
        let vpnDict: NSDictionary = [
            "Label": "org.openvpn.client",
            "ProgramArguments": ["/bin/sh"]
        ]
        vpnDict.write(to: vpnPlist, atomically: true)

        let parsedVpn = try #require(BackgroundItemsScanner.parseLaunchPlist(
            at: vpnPlist,
            scope: .globalLaunchDaemon,
            catalog: catalog,
            runningServices: [:]
        ))
        #expect(parsedVpn.status == .installedApp)
        #expect(parsedVpn.matchedAppName == "OpenVPN Connect")
        #expect(parsedVpn.recommendation == .keepRecommended)
    }

    @Test("Parses sfltool dumpbtm output to find deleted and trashed ghost apps")
    func testParseStaleBTMOutput() {
        let sampleOutput = """
        ========================
         Records for UID 502 : ABCDEF
        ========================
         Items:

         #1:
                         Name: App for Google Search
                         Type: app (0x2)
                          URL: /Applications/NonExistent-PikaRaco-Test-App.app
            Bundle Identifier: com.codeloop.App-for-Google

         #2:
                         Name: MODA ODF Application Tools
                         Type: app (0x2)
                          URL: /Users/502/.Trash/MODA ODF Application Tools.app
            Bundle Identifier: com.moda.modaodfapplicationtools

         #3:
                         Name: System
                         Type: app (0x2)
                          URL: /System
            Bundle Identifier: com.example.existing
        """

        let stale = BackgroundItemsScanner.parseStaleBTMOutput(
            sampleOutput,
            currentUID: 502,
            homePath: "/Users/nero"
        )

        #expect(stale.count == 2)
        let deleted = stale.first { $0.name == "App for Google Search" }
        let trashed = stale.first { $0.name == "MODA ODF Application Tools" }
        #expect(deleted?.reason == .appDeleted)
        #expect(trashed?.reason == .appInTrash)
        #expect(trashed?.urlPath == "/Users/nero/.Trash/MODA ODF Application Tools.app")
    }
}
