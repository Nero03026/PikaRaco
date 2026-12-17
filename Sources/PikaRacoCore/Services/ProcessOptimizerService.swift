import Darwin
import Foundation

public struct ProcessSnapshot: Sendable {
    public let topMemory, topCPU: [ProcessUsageItem]; public let statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)]
    public init(topMemory: [ProcessUsageItem] = [], topCPU: [ProcessUsageItem] = [], statsByPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]) {
        self.topMemory = topMemory; self.topCPU = topCPU; self.statsByPID = statsByPID
    }
}

public actor ProcessOptimizerService {
    private var previousCPUNanos: [Int32: UInt64] = [:], previousSampleTime: UInt64 = 0
    private var pidBuf = [Int32](repeating: 0, count: 1024), nameBuf = [UInt8](repeating: 0, count: 256)
    public static let timebase: (numer: UInt64, denom: UInt64) = { var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb); return (UInt64(tb.numer), max(1, UInt64(tb.denom))) }()
    public static let protectedProcessNames: Set<String> = [
        "kernel_task", "launchd", "windowserver", "loginwindow", "finder", "dock", "systemuiserver", "controlcenter", "coreaudiod", "bluetoothd",
        "configd", "syslogd", "distnoted", "cfprefsd", "trustd", "securityd", "tccd", "spotlight", "mds", "mds_stores", "opendirectoryd", "powerd", "thermald", "pikaraco"
    ]
    private static let protectedBundleIDs: Set<String> = ["com.pikaraco.cleaner", "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter"]

    public init() {}

    public static func isProtectedProcess(pid: Int32, name: String, bundleIdentifier: String?) -> Bool {
        pid <= 100 || pid == getpid() || protectedProcessNames.contains(name.lowercased()) || (bundleIdentifier.map { protectedBundleIDs.contains($0.lowercased()) } ?? false)
    }

    @inline(__always)
    public static func machTicksToNanos(_ ticks: UInt64, numer: UInt64 = timebase.numer, denom: UInt64 = timebase.denom) -> UInt64 {
        let d = max(1, denom), p = ticks.multipliedFullWidth(by: numer)
        return p.high >= d ? UInt64.max : d.dividingFullWidth(p).quotient
    }

    public func sampleProcesses(runningApps: [Int32: RunningAppMetadata] = [:], limit: Int = 12) -> ProcessSnapshot {
        let cap = max(0, limit), now = DispatchTime.now().uptimeNanoseconds
        let elapsed = previousSampleTime > 0 && now > previousSampleTime ? (now - previousSampleTime) : 0
        defer { previousSampleTime = now }
        let uid = geteuid(), listType = UInt32(uid == 0 ? PROC_ALL_PIDS : PROC_UID_ONLY)
        let needed = proc_listpids(listType, uid, nil, 0); guard needed > 0 else { return ProcessSnapshot() }
        let slots = Int(needed) / MemoryLayout<Int32>.stride + 64
        if pidBuf.count < slots { pidBuf = [Int32](repeating: 0, count: slots) }
        let pidCount = Int(proc_listpids(listType, uid, &pidBuf, Int32(pidBuf.count * MemoryLayout<Int32>.stride))) / MemoryLayout<Int32>.stride
        guard pidCount > 0 else { return ProcessSnapshot() }

        let infoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
        var byPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:], nextCPU: [Int32: UInt64] = [:], topMem: [ProcessUsageItem] = [], topCPU: [ProcessUsageItem] = []
        byPID.reserveCapacity(pidCount); nextCPU.reserveCapacity(pidCount)

        for i in 0..<pidCount {
            let pid = pidBuf[i]; guard pid > 0 else { continue }
            var ti = proc_taskinfo(); guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, infoSize) == infoSize else { continue }
            let mem = Int64(ti.pti_resident_size), cpuNanos = Self.machTicksToNanos(ti.pti_total_user &+ ti.pti_total_system)
            nextCPU[pid] = cpuNanos
            let cpu = (elapsed > 0 && previousCPUNanos[pid].map { cpuNanos >= $0 } == true) ? (Double(cpuNanos - previousCPUNanos[pid]!) / Double(elapsed)) * 100.0 : 0
            byPID[pid] = (cpu, mem)
            guard cap > 0 && (mem >= 4 * 1024 * 1024 || cpu >= 1.0) else { continue }
            let qM = topMem.count < cap || mem > (topMem.last?.memoryBytes ?? 0), qC = topCPU.count < cap || cpu > (topCPU.last?.cpuPercent ?? 0)
            guard qM || qC else { continue }
            let meta = runningApps[pid], nLen = Int(proc_name(pid, &nameBuf, UInt32(nameBuf.count)))
            let raw = nLen > 0 ? String(decoding: nameBuf.prefix(nLen), as: UTF8.self) : (meta?.localizedName ?? "PID \(pid)")
            let item = Self.makeItem(pid: pid, rawComm: raw, cpu: cpu, mem: mem, meta: meta)
            if qM { Self.insertTop(&topMem, item, cap: cap) { $0.memoryBytes > $1.memoryBytes } }
            if qC { Self.insertTop(&topCPU, item, cap: cap) { $0.cpuPercent > $1.cpuPercent } }
        }
        previousCPUNanos = nextCPU
        return ProcessSnapshot(topMemory: topMem, topCPU: topCPU, statsByPID: byPID)
    }

    public static func parsePSOutput(_ output: String, runningApps: [Int32: RunningAppMetadata] = [:], limit: Int = 12) -> ProcessSnapshot {
        let cap = max(0, limit); var topMem: [ProcessUsageItem] = [], topCPU: [ProcessUsageItem] = [], byPID: [Int32: (cpu: Double, memoryBytes: Int64)] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let p = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard p.count == 4, let pid = Int32(p[0]), let cRaw = Double(p[1]), cRaw.isFinite, let rss = Int64(p[2]) else { continue }
            let cpu = max(0, cRaw), mem = saturatingMul(rss, 1024), raw = p[3].trimmingCharacters(in: .whitespaces)
            byPID[pid] = (cpu, mem); guard cap > 0 && (mem >= 4 * 1024 * 1024 || cpu >= 1.0) else { continue }
            let item = makeItem(pid: pid, rawComm: raw, cpu: cpu, mem: mem, meta: runningApps[pid])
            insertTop(&topMem, item, cap: cap) { $0.memoryBytes > $1.memoryBytes }
            insertTop(&topCPU, item, cap: cap) { $0.cpuPercent > $1.cpuPercent }
        }
        return ProcessSnapshot(topMemory: topMem, topCPU: topCPU, statsByPID: byPID)
    }

    private static func makeItem(pid: Int32, rawComm: String, cpu: Double, mem: Int64, meta: RunningAppMetadata?) -> ProcessUsageItem {
        ProcessUsageItem(pid: pid, name: meta?.localizedName ?? rawComm, commandName: rawComm, bundleIdentifier: meta?.bundleIdentifier, appPath: meta?.bundlePath, cpuPercent: cpu, memoryBytes: mem, isProtectedSystemProcess: isProtectedProcess(pid: pid, name: rawComm, bundleIdentifier: meta?.bundleIdentifier))
    }

    @inline(__always) private static func insertTop(_ list: inout [ProcessUsageItem], _ item: ProcessUsageItem, cap: Int, by before: (ProcessUsageItem, ProcessUsageItem) -> Bool) {
        var i = list.count; while i > 0 && before(item, list[i - 1]) { i -= 1 }
        if i < cap { list.insert(item, at: i); if list.count > cap { list.removeLast() } }
    }

    public nonisolated func terminateCLIProcess(pid: Int32, name: String, bundleIdentifier: String?, force: Bool = false) -> (succeeded: Bool, message: String) {
        if Self.isProtectedProcess(pid: pid, name: name, bundleIdentifier: bundleIdentifier) { return (false, "基於系統安全保護，禁止結束核心處理程序「\(name)」") }
        return kill(pid, force ? SIGKILL : SIGTERM) == 0 ? (true, "已送出\(force ? "強制結束" : "安全關閉")訊號給「\(name)」(PID \(pid))") : (false, "無法關閉「\(name)」：\(String(cString: strerror(errno)))")
    }

    public func purgeDiskCache() async -> (succeeded: Bool, message: String) {
        await Task.detached(priority: .userInitiated) {
            let r = ShellRunner.runAdminShell("/usr/sbin/purge")
            return r.status == 0 ? (true, "已釋放系統非活動磁碟快取（Purge 完成）！") : (false, r.stderr.isEmpty ? "已取消管理員授權" : r.stderr)
        }.value
    }

    public func setBackgroundServiceRunning(_ item: BackgroundLoginItem, shouldRun: Bool) async -> (succeeded: Bool, message: String) {
        let p = item.plistURL.standardizedFileURL.path
        guard p.hasSuffix(".plist"), FileManager.default.fileExists(atPath: p), !p.contains("\n"), !p.contains("\r") else { return (false, "找不到有效的服務設定檔：\(item.label)") }
        let verb = shouldRun ? "啟動" : "暫停", sub = shouldRun ? "bootstrap" : "bootout", uid = getuid()
        if !item.scope.requiresAdmin {
            return await Task.detached(priority: .userInitiated) {
                let r = ShellRunner.run(CommandSpec(executable: "/bin/launchctl", arguments: [sub, "gui/\(uid)", p]))
                return r.status == 0 ? (true, "已\(verb)背景服務「\(item.friendlyName)」") : (false, "\(verb)服務失敗：\(r.stderr.isEmpty ? "錯誤碼 \(r.status)" : r.stderr)")
            }.value
        }
        guard SafeFileOperations().isAllowedAdminTrashPath(item.plistURL) else { return (false, "基於安全限制，不允許控制此系統路徑的服務") }
        let dom = item.scope == .globalLaunchDaemon ? "system" : "gui/\(uid)"
        return await Task.detached(priority: .userInitiated) {
            let r = ShellRunner.runAdminShell("/bin/launchctl \(sub) \(dom) \(ShellRunner.singleQuote(p))")
            return r.status == 0 ? (true, "已\(verb)系統背景服務「\(item.friendlyName)」") : (false, r.stderr.isEmpty ? "已取消管理員授權" : r.stderr)
        }.value
    }
}
