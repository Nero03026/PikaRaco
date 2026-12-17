import Darwin
import Foundation

public actor SystemMonitorService {
    private var prevCPU: host_cpu_load_info?
    public init() {}

    public func sampleMetrics() -> SystemMetrics {
        let cpu = readCPU(), mem = readMem(), swap = readSwap(), disk = readDisk()
        let ratio = mem.total > 0 ? Double(mem.used) / Double(mem.total) : 0
        var lvl: Int32 = 0, sz = MemoryLayout<Int32>.stride
        let pressure: MemoryPressureLevel = sysctlbyname("kern.memorystatus_vm_pressure_level", &lvl, &sz, nil, 0) == 0
            ? (lvl >= 4 ? .critical : ((lvl == 2 || (swap.used > 4 * 1024 * 1024 * 1024 && ratio > 0.85)) ? .warning : .normal))
            : (ratio > 0.90 ? .critical : (ratio > 0.78 ? .warning : .normal))
        return SystemMetrics(cpuUsagePercent: cpu.0, cpuUserPercent: cpu.1, cpuSystemPercent: cpu.2, totalMemoryBytes: mem.total, usedMemoryBytes: mem.used, activeMemoryBytes: mem.active, wiredMemoryBytes: mem.wired, compressedMemoryBytes: mem.comp, freeMemoryBytes: mem.free, swapUsedBytes: swap.used, swapTotalBytes: swap.total, memoryPressure: pressure, totalDiskBytes: disk.0, availableDiskBytes: disk.1, usedDiskBytes: disk.2, purgeableDiskBytes: disk.3, uptimeSeconds: ProcessInfo.processInfo.systemUptime)
    }

    private func readCPU() -> (Double, Double, Double) {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        guard ok == KERN_SUCCESS else { return (0, 0, 0) }; defer { prevCPU = info }; guard let p = prevCPU else { return (0, 0, 0) }
        let u = Double(info.cpu_ticks.0 &- p.cpu_ticks.0) + Double(info.cpu_ticks.3 &- p.cpu_ticks.3), s = Double(info.cpu_ticks.1 &- p.cpu_ticks.1), sum = u + s + Double(info.cpu_ticks.2 &- p.cpu_ticks.2)
        return sum > 0 ? (min(100, max(0, ((u + s) / sum) * 100)), min(100, max(0, (u / sum) * 100)), min(100, max(0, (s / sum) * 100))) : (0, 0, 0)
    }

    private func readMem() -> (total: UInt64, used: UInt64, active: UInt64, wired: UInt64, comp: UInt64, free: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory; var vm = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard ok == KERN_SUCCESS else { return (total, 0, 0, 0, 0, total) }
        let ps = UInt64(max(4096, sysconf(_SC_PAGESIZE))), a = UInt64(vm.active_count) &* ps, w = UInt64(vm.wire_count) &* ps, c = UInt64(vm.compressor_page_count) &* ps
        let sum = a.addingReportingOverflow(w).overflow ? total : (a + w).addingReportingOverflow(c).overflow ? total : a + w + c
        let used = min(total, sum); return (total, used, a, w, c, total - used)
    }

    private func readSwap() -> (used: UInt64, total: UInt64) { var sw = xsw_usage(), sz = MemoryLayout<xsw_usage>.stride; return sysctlbyname("vm.swapusage", &sw, &sz, nil, 0) == 0 ? (sw.xsu_used, sw.xsu_total) : (0, 0) }

    private func readDisk() -> (Int64, Int64, Int64, Int64) {
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) else { return (0, 0, 0, 0) }
        let total = max(0, Int64(v.volumeTotalCapacity ?? 0)), raw = max(0, Int64(v.volumeAvailableCapacity ?? 0)), avail = min(total, max(0, v.volumeAvailableCapacityForImportantUsage ?? raw))
        return (total, avail, total - avail, max(0, avail - raw))
    }
}
