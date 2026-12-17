import Darwin
import Foundation

public struct ProcessSnapshot: Sendable {
    public let topMemory: [ProcessUsageItem]
    public let topCPU: [ProcessUsageItem]
    public let statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)]

    public init(topMemory: [ProcessUsageItem] = [], topCPU: [ProcessUsageItem] = [], statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]) {
        self.topMemory = topMemory; self.topCPU = topCPU; self.statsByPID = statsByPID
    }
}

/// Direct Darwin `libproc` zero-fork process sampler + safe optimizer.
/// Replaces spawning `/bin/ps` every tick (sub-millisecond sampling vs ~35ms fork/exec!).
public actor ProcessOptimizerService {
    private var previousCPUNanos: [Int32: UInt64] = [:]
    private var previousSampleTime: UInt64 = 0

    public init() {}

    public static let protectedProcessNames: Set<String> = [
        "kernel_task", "launchd", "windowserver", "loginwindow", "finder", "dock",
        "systemuiserver", "controlcenter", "coreaudiod", "bluetoothd", "configd", "syslogd",
        "distnoted", "cfprefsd", "trustd", "securityd", "tccd", "spotlight", "mds",
        "mds_stores", "opendirectoryd", "powerd", "thermald", "pikaraco"
    ]

    public static func isProtectedProcess(pid: Int32, name: String, bundleIdentifier: String?) -> Bool {
        if pid <= 100 || pid == getpid() { return true }
        if protectedProcessNames.contains(name.lowercased()) { return true }
        if let bid = bundleIdentifier?.lowercased() {
            let protectedBids: Set<String> = [
                "com.pikaraco.cleaner", "com.apple.finder", "com.apple.dock",
                "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter"
            ]
            if protectedBids.contains(bid) { return true }
        }
        return false
    }

    /// Zero-fork Darwin `libproc` process sampler (~0.5ms vs ~35ms `/bin/ps`).
    public func sampleProcesses(runningApps: [Int32: RunningAppMetadata] = [:], limit: Int = 12) -> ProcessSnapshot {
        let nowNanos = DispatchTime.now().uptimeNanoseconds
        let elapsedNanos = previousSampleTime > 0 && nowNanos > previousSampleTime ? (nowNanos - previousSampleTime) : 0
        defer { previousSampleTime = nowNanos }

        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return ProcessSnapshot() }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.stride))
        let pidCount = Int(bytes) / MemoryLayout<Int32>.stride
        guard pidCount > 0 else { return ProcessSnapshot() }

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let numer = UInt64(timebase.numer), denom = max(1, UInt64(timebase.denom))

        var allItems: [ProcessUsageItem] = []
        var byPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]
        var nextCPUNanos: [Int32: UInt64] = [:]
        var nameBuf = [UInt8](repeating: 0, count: 256)

        for i in 0..<pidCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var taskInfo = proc_taskinfo()
            let infoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, infoSize) == infoSize else { continue }

            let memBytes = Int64(taskInfo.pti_resident_size)
            let totalRaw = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let cpuNanos = (totalRaw / denom) &* numer
            nextCPUNanos[pid] = cpuNanos

            let cpuPct: Double = {
                guard elapsedNanos > 0, let prev = previousCPUNanos[pid], cpuNanos >= prev else { return 0 }
                return (Double(cpuNanos - prev) / Double(elapsedNanos)) * 100.0
            }()

            byPID[pid] = (cpu: cpuPct, memoryBytes: memBytes)
            guard memBytes >= 4 * 1024 * 1024 || cpuPct >= 1.0 else { continue }

            let meta = runningApps[pid]
            let rawComm: String = {
                let len = Int(proc_name(pid, &nameBuf, UInt32(nameBuf.count)))
                return len > 0 ? String(decoding: nameBuf.prefix(len), as: UTF8.self) : (meta?.localizedName ?? "PID \(pid)")
            }()

            let displayName = meta?.localizedName ?? rawComm
            let isProtected = Self.isProtectedProcess(pid: pid, name: rawComm, bundleIdentifier: meta?.bundleIdentifier)
            allItems.append(ProcessUsageItem(
                pid: pid, name: displayName, commandName: rawComm,
                bundleIdentifier: meta?.bundleIdentifier, appPath: meta?.bundlePath,
                cpuPercent: cpuPct, memoryBytes: memBytes, isProtectedSystemProcess: isProtected
            ))
        }

        previousCPUNanos = nextCPUNanos
        return ProcessSnapshot(
            topMemory: Array(allItems.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(limit)),
            topCPU: Array(allItems.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(limit)),
            statsByPID: byPID
        )
    }

    public static func parsePSOutput(_ output: String, runningApps: [Int32: RunningAppMetadata] = [:], limit: Int = 12) -> ProcessSnapshot {
        var allItems: [ProcessUsageItem] = []
        var byPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]

        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let rssKB = Int64(parts[2]) else { continue }

            let rawComm = String(parts[3]).trimmingCharacters(in: .whitespaces)
            let memoryBytes = max(0, rssKB * 1024)
            byPID[pid] = (cpu: cpu, memoryBytes: memoryBytes)
            guard memoryBytes >= 4 * 1024 * 1024 || cpu >= 1.0 else { continue }

            let meta = runningApps[pid]
            allItems.append(ProcessUsageItem(
                pid: pid, name: meta?.localizedName ?? rawComm, commandName: rawComm,
                bundleIdentifier: meta?.bundleIdentifier, appPath: meta?.bundlePath,
                cpuPercent: cpu, memoryBytes: memoryBytes,
                isProtectedSystemProcess: isProtectedProcess(pid: pid, name: rawComm, bundleIdentifier: meta?.bundleIdentifier)
            ))
        }
        return ProcessSnapshot(
            topMemory: Array(allItems.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(limit)),
            topCPU: Array(allItems.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(limit)),
            statsByPID: byPID
        )
    }

    public nonisolated func terminateCLIProcess(pid: Int32, name: String, bundleIdentifier: String?, force: Bool = false) -> (succeeded: Bool, message: String) {
        if Self.isProtectedProcess(pid: pid, name: name, bundleIdentifier: bundleIdentifier) {
            return (false, "基於系統安全保護，禁止結束核心程序「\(name)」")
        }
        let result = kill(pid, force ? SIGKILL : SIGTERM)
        return result == 0
            ? (true, "已送出\(force ? "強制結束" : "安全關閉")訊號給「\(name)」(PID \(pid))")
            : (false, "無法關閉「\(name)」：\(String(cString: strerror(errno)))")
    }

    public func purgeDiskCache() async -> (succeeded: Bool, message: String) {
        await Task.detached(priority: .userInitiated) {
            let res = ShellRunner.runAdminShell("/usr/sbin/purge")
            return res.status == 0
                ? (true, "已釋放系統非活動磁碟快取（Purge 完成）！")
                : (false, res.stderr.isEmpty ? "已取消管理員授權" : res.stderr)
        }.value
    }

    public func setBackgroundServiceRunning(_ item: BackgroundLoginItem, shouldRun: Bool) async -> (succeeded: Bool, message: String) {
        let plistPath = item.plistURL.standardizedFileURL.path
        guard plistPath.hasSuffix(".plist"), FileManager.default.fileExists(atPath: plistPath),
              !plistPath.contains("\n"), !plistPath.contains("\r") else {
            return (false, "找不到有效的服務設定檔：\(item.label)")
        }

        let verb = shouldRun ? "啟動" : "暫停"
        let subcmd = shouldRun ? "bootstrap" : "bootout"
        let uid = getuid()

        if !item.scope.requiresAdmin {
            return await Task.detached(priority: .userInitiated) {
                let res = ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: [subcmd, "gui/\(uid)", plistPath]))
                return res.status == 0
                    ? (true, "已\(verb)背景服務「\(item.friendlyName)」")
                    : (false, "\(verb)服務失敗：\(res.stderr.isEmpty ? "錯誤碼 \(res.status)" : res.stderr)")
            }.value
        }

        guard SafeFileOperations().isAllowedAdminTrashPath(item.plistURL) else {
            return (false, "基於安全限制，不允許控制此系統路徑的服務")
        }
        let domain = item.scope == .globalLaunchDaemon ? "system" : "gui/\(uid)"
        let cmd = "/bin/launchctl \(subcmd) \(domain) \(ShellRunner.singleQuote(plistPath))"
        return await Task.detached(priority: .userInitiated) {
            let res = ShellRunner.runAdminShell(cmd)
            return res.status == 0
                ? (true, "已\(verb)系統背景服務「\(item.friendlyName)」")
                : (false, res.stderr.isEmpty ? "已取消管理員授權" : res.stderr)
        }.value
    }
}
