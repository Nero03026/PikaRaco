import Darwin
import Foundation

public actor SystemMonitorService {
    private var previousCPUInfo: host_cpu_load_info?
    public init() {}

    public func sampleMetrics() -> SystemMetrics {
        let cpu = readCPUUsage(), mem = readMemoryStats(), swap = readSwapUsage(), disk = readDiskStats()
        let pressure = readMemoryPressure(usedRatio: mem.total > 0 ? Double(mem.used) / Double(mem.total) : 0, swapUsed: swap.used)
        return SystemMetrics(
            cpuUsagePercent: cpu.total, cpuUserPercent: cpu.user, cpuSystemPercent: cpu.system,
            totalMemoryBytes: mem.total, usedMemoryBytes: mem.used, activeMemoryBytes: mem.active,
            wiredMemoryBytes: mem.wired, compressedMemoryBytes: mem.compressed, freeMemoryBytes: mem.free,
            swapUsedBytes: swap.used, swapTotalBytes: swap.total, memoryPressure: pressure,
            totalDiskBytes: disk.total, availableDiskBytes: disk.available, usedDiskBytes: disk.used,
            purgeableDiskBytes: disk.purgeable, uptimeSeconds: ProcessInfo.processInfo.systemUptime
        )
    }

    private func readCPUUsage() -> (total: Double, user: Double, system: Double) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return (0, 0, 0) }
        defer { previousCPUInfo = info }
        guard let prev = previousCPUInfo else { return (0, 0, 0) }
        let u = Double(info.cpu_ticks.0 &- prev.cpu_ticks.0) + Double(info.cpu_ticks.3 &- prev.cpu_ticks.3)
        let s = Double(info.cpu_ticks.1 &- prev.cpu_ticks.1), idle = Double(info.cpu_ticks.2 &- prev.cpu_ticks.2)
        let sum = u + s + idle
        guard sum > 0 else { return (0, 0, 0) }
        return (min(100, max(0, ((u + s) / sum) * 100)), (u / sum) * 100, (s / sum) * 100)
    }

    private func readMemoryStats() -> (total: UInt64, used: UInt64, active: UInt64, wired: UInt64, compressed: UInt64, free: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return (total, 0, 0, 0, 0, total) }
        let ps = UInt64(max(4096, sysconf(_SC_PAGESIZE)))
        let active = UInt64(vm.active_count) * ps, wired = UInt64(vm.wire_count) * ps, comp = UInt64(vm.compressor_page_count) * ps
        let used = min(total, active + wired + comp)
        return (total, used, active, wired, comp, total > used ? total - used : 0)
    }

    private func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var sw = xsw_usage(); var size = MemoryLayout<xsw_usage>.stride
        return sysctlbyname("vm.swapusage", &sw, &size, nil, 0) == 0 ? (sw.xsu_used, sw.xsu_total) : (0, 0)
    }

    private func readMemoryPressure(usedRatio: Double, swapUsed: UInt64) -> MemoryPressureLevel {
        var level: Int32 = 0; var size = MemoryLayout<Int32>.stride
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            if level >= 4 { return .critical }
            if level == 2 || (swapUsed > 4 * 1024 * 1024 * 1024 && usedRatio > 0.85) { return .warning }
            return .normal
        }
        return usedRatio > 0.90 ? .critical : (usedRatio > 0.78 ? .warning : .normal)
    }

    private func readDiskStats() -> (total: Int64, available: Int64, used: Int64, purgeable: Int64) {
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) else {
            return (0, 0, 0, 0)
        }
        let total = Int64(v.volumeTotalCapacity ?? 0)
        let avail = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        let raw = Int64(v.volumeAvailableCapacity ?? 0)
        return (total, avail, max(0, total - avail), max(0, avail - raw))
    }
}
