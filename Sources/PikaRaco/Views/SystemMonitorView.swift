import AppKit
import PikaRacoCore
import SwiftUI

struct SystemMonitorView: View {
    @Environment(AppState.self) private var appState
    @State private var processTab: ProcessSortTab = .memory
    @State private var showPurgeConfirm = false
    @State private var forceKillCandidate: ProcessUsageItem?

    enum ProcessSortTab: String, CaseIterable, Identifiable {
        case memory = "高記憶體消耗", cpu = "高 CPU 消耗"
        var id: String { rawValue }
    }

    private var displayed: [ProcessUsageItem] { processTab == .memory ? appState.topMemoryProcesses : appState.topCPUProcesses }
    private var pressureColor: Color {
        switch appState.metrics.memoryPressure {
        case .normal: WashiPalette.matchaSage
        case .warning: WashiPalette.anzuAmber
        case .critical: WashiPalette.tokiCoral
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: "效能最佳化與系統監控",
                subtitle: "監控記憶體壓力與 Swap 用量、揪出高耗能程序安全關閉，並保留所有垃圾桶清理紀錄",
                icon: SidebarSection.systemMonitor.sfSymbol, colors: SidebarSection.systemMonitor.gradientColors
            ) {
                Button { Task { await appState.refreshProcesses() } } label: { Label("重新整理", systemImage: "arrow.clockwise") }
                    .buttonStyle(.bordered).controlSize(.small)
                GlowActionButton(title: appState.isPurgingCache ? "釋放中" : "釋放系統快取", icon: "memorychip",
                                 colors: [WashiPalette.fujiViolet, WashiPalette.aiIndigo], isLoading: appState.isPurgingCache, compact: true) {
                    showPurgeConfirm = true
                }
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    if let warning = appState.highLoadWarning {
                        HStack(spacing: 14) {
                            GradientIconBadge(icon: "exclamationmark.triangle.fill", colors: [WashiPalette.anzuAmber, WashiPalette.tokiCoral], size: 38, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("偵測到系統高負載：\(warning)").font(.callout.bold())
                                Text("可從下方「高耗能程序最佳化」關閉非必要的應用程式，或於「登入項目」暫停背景開發服務。").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.glassCard(cornerRadius: 16, padding: 16, highlight: WashiPalette.tokiCoral)
                    }

                    HStack(spacing: 20) {
                        ringCard(appState.metrics.cpuUsagePercent / 100, "CPU 負載", String(format: "%.1f%%", appState.metrics.cpuUsagePercent), "",
                                 WashiPalette.matchaSage, WashiPalette.matchaSoft,
                                 String(format: "使用者 %.1f%% · 系統 %.1f%%", appState.metrics.cpuUserPercent, appState.metrics.cpuSystemPercent))
                        VStack(spacing: 12) {
                            RingGaugeView(progress: appState.metrics.memoryUsageRatio, title: "記憶體",
                                          valueText: "\(Int(appState.metrics.memoryUsageRatio * 100))%",
                                          subtitle: ByteFormat.string(from: Int64(appState.metrics.usedMemoryBytes)),
                                          color: WashiPalette.fujiViolet, secondaryColor: WashiPalette.fujiSoft, size: 130, lineWidth: 10)
                            HStack(spacing: 8) {
                                TagPill(text: "壓力：\(appState.metrics.memoryPressure.rawValue)", color: pressureColor)
                                Text("Swap \(ByteFormat.string(from: Int64(appState.metrics.swapUsedBytes)))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity).glassCard(cornerRadius: 18, padding: 22)
                        ringCard(appState.metrics.diskUsageRatio, "磁碟使用", "\(Int(appState.metrics.diskUsageRatio * 100))%",
                                 "剩餘 \(ByteFormat.string(from: appState.metrics.availableDiskBytes))",
                                 appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.tokiCoral : WashiPalette.aiIndigo,
                                 appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.anzuAmber : WashiPalette.asagiSoft,
                                 "可清除空間 \(ByteFormat.string(from: appState.metrics.purgeableDiskBytes))")
                    }

                    topProcessesPanel

                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Label("CPU 即時波形", systemImage: "waveform.path.ecg").font(.headline)
                                Spacer()
                                Text("開機時間：\(formatUptime(appState.metrics.uptimeSeconds))").font(.caption).foregroundStyle(.secondary)
                            }
                            SparklineChart(samples: appState.cpuHistory, showGrid: true)
                                .frame(height: 118).padding(10).background(WashiPalette.matchaSage.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.frame(maxWidth: .infinity).glassCard(cornerRadius: 18, padding: 20)

                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("記憶體組成與 Swap", systemImage: "memorychip").font(.headline)
                                Spacer()
                                Text("總計 \(ByteFormat.string(from: Int64(appState.metrics.totalMemoryBytes)))").font(.caption).foregroundStyle(.secondary)
                            }
                            memRow("使用中 (Active)", appState.metrics.activeMemoryBytes, WashiPalette.fujiViolet)
                            memRow("核心固定 (Wired)", appState.metrics.wiredMemoryBytes, WashiPalette.anzuAmber)
                            memRow("已壓縮 (Compressed)", appState.metrics.compressedMemoryBytes, WashiPalette.asagiTeal)
                            memRow("可用空間 (Free)", appState.metrics.freeMemoryBytes, WashiPalette.matchaSage)
                            if appState.metrics.swapTotalBytes > 0 {
                                Divider().opacity(0.4)
                                HStack {
                                    Text("硬碟交換空間 (Swap)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(ByteFormat.string(from: Int64(appState.metrics.swapUsedBytes))) / \(ByteFormat.string(from: Int64(appState.metrics.swapTotalBytes)))")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(appState.metrics.swapUsedBytes > 2 * 1024 * 1024 * 1024 ? WashiPalette.tokiCoral : .secondary)
                                }
                            }
                        }.frame(maxWidth: .infinity).glassCard(cornerRadius: 18, padding: 20)
                    }

                    auditSection
                }.padding(.horizontal, 28).padding(.bottom, 30).padding(.top, 8)
            }
        }
        .alert("釋放系統非活動磁碟快取 (Purge)？", isPresented: $showPurgeConfirm) {
            Button("取消", role: .cancel) {}
            Button("確認釋放 (需管理員授權)") { Task { await appState.purgeMemoryCache() } }
        } message: {
            Text("將執行 `/usr/sbin/purge` 清空非活動的檔案系統緩衝快取。\n\n• 不會關閉任何執行中的應用程式或遺失資料。\n• 適合在記憶體壓力偏高或啟動大型工具前使用。")
        }
        .alert("確定要強制結束程序？", isPresented: Binding(get: { forceKillCandidate != nil }, set: { if !$0 { forceKillCandidate = nil } })) {
            Button("取消", role: .cancel) { forceKillCandidate = nil }
            Button("強制結束", role: .destructive) {
                if let p = forceKillCandidate { forceKillCandidate = nil; Task { await appState.terminateProcess(p, force: true) } }
            }
        } message: {
            if let p = forceKillCandidate { Text("強制結束「\(p.name)」(PID \(p.pid)) 可能導致未儲存的工作遺失，建議優先使用「安全關閉」。") }
        }
    }

    private func ringCard(_ prog: Double, _ title: String, _ val: String, _ sub: String, _ c1: Color, _ c2: Color, _ foot: String) -> some View {
        VStack(spacing: 14) {
            RingGaugeView(progress: prog, title: title, valueText: val, subtitle: sub, color: c1, secondaryColor: c2, size: 130, lineWidth: 10)
            Text(foot).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).glassCard(cornerRadius: 18, padding: 22)
    }

    private var topProcessesPanel: some View {
        let maxMem = max(1, displayed.map(\.memoryBytes).max() ?? 1)
        let maxCPU = max(100.0, displayed.map(\.cpuPercent).max() ?? 100.0)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("高耗能程序最佳化（即時排行榜）", systemImage: "bolt.shield.fill").font(.headline)
                    Text("關閉暫時不需要的高耗電或吃記憶體程式，是最直接有感的最佳化（系統核心已自動保護鎖定）").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(ProcessSortTab.allCases) { tab in
                        FilterChipPill(title: tab.rawValue, isSelected: processTab == tab,
                                       color: tab == .memory ? WashiPalette.fujiViolet : WashiPalette.matchaSage) { processTab = tab }
                    }
                }
            }
            if displayed.isEmpty {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在讀取執行中程序資訊...").font(.callout).foregroundStyle(.secondary) }.padding(.vertical, 16)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(displayed) { proc in
                        let ratio = processTab == .memory ? Double(proc.memoryBytes) / Double(maxMem) : proc.cpuPercent / maxCPU
                        let color = proc.isHighCPU ? WashiPalette.tokiCoral : (processTab == .memory ? WashiPalette.fujiViolet : WashiPalette.matchaSage)
                        GlassRowCard(accent: color, cornerRadius: 13) {
                            HStack(spacing: 14) {
                                if let appPath = proc.appPath {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: appPath)).resizable().frame(width: 34, height: 34)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.14))
                                        Image(systemName: proc.isProtectedSystemProcess ? "lock.shield" : "terminal").font(.system(size: 14, weight: .medium)).foregroundStyle(color)
                                    }.frame(width: 34, height: 34)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(proc.name).font(.callout.weight(.semibold)).lineLimit(1)
                                        Text("PID \(proc.pid)").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                                        if proc.isHighCPU { TagPill(text: "高 CPU 負載", color: WashiPalette.tokiCoral) }
                                        if proc.isProtectedSystemProcess { TagPill(text: "系統保護", color: .secondary) }
                                        Spacer()
                                        Text(String(format: "CPU %.1f%%", proc.cpuPercent)).font(.caption.monospacedDigit())
                                            .foregroundStyle(proc.isHighCPU ? WashiPalette.tokiCoral : .secondary).frame(width: 78, alignment: .trailing)
                                        Text(ByteFormat.string(from: proc.memoryBytes)).font(.callout.weight(.bold).monospacedDigit()).frame(width: 82, alignment: .trailing)
                                    }
                                    CapsuleBar(ratio: ratio, color: color, height: 5)
                                }
                                if proc.isProtectedSystemProcess {
                                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary).frame(width: 76)
                                } else {
                                    HStack(spacing: 6) {
                                        Button("安全關閉") { Task { await appState.terminateProcess(proc, force: false) } }.buttonStyle(.bordered).controlSize(.small)
                                        Button { forceKillCandidate = proc } label: { Image(systemName: "xmark.octagon").foregroundStyle(WashiPalette.tokiCoral) }
                                            .buttonStyle(.borderless).help("強制結束無回應程序")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.glassCard(cornerRadius: 18, padding: 20)
    }

    private var auditSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("本次安全清理紀錄 (\(appState.operationHistory.count))", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                if appState.totalSessionReclaimedBytes > 0 { TagPill(text: "累計釋放 \(ByteFormat.string(from: appState.totalSessionReclaimedBytes))", color: WashiPalette.matchaSage) }
                Button { appState.openTrashInFinder() } label: { Label("開啟垃圾桶", systemImage: "trash") }.buttonStyle(.bordered).controlSize(.small)
            }
            if appState.operationHistory.isEmpty {
                Text("本次尚未執行任何清理操作。所有移至垃圾桶的項目都會完整記錄於此，並可一鍵在垃圾桶中找回還原。").font(.callout).foregroundStyle(.secondary).padding(.vertical, 10)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(appState.operationHistory) { entry in
                        GlassRowCard(cornerRadius: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(entry.succeeded ? WashiPalette.matchaSage : WashiPalette.tokiCoral)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.originalURL.lastPathComponent).font(.callout.weight(.semibold))
                                    Text(entry.succeeded ? entry.originalURL.path : (entry.errorMessage ?? "操作失敗"))
                                        .font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Text(ByteFormat.string(from: entry.reclaimedBytes)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                if let trashed = entry.trashedURL {
                                    Button("在垃圾桶中顯示") { appState.revealInFinder(trashed) }.buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
        }.glassCard(cornerRadius: 18, padding: 20)
    }

    private func memRow(_ title: String, _ bytes: UInt64, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(title).font(.caption.weight(.medium)) }
                Spacer()
                Text(ByteFormat.string(from: Int64(bytes))).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            }
            CapsuleBar(ratio: Double(bytes) / Double(max(1, appState.metrics.totalMemoryBytes)), color: color)
        }
    }

    private func formatUptime(_ s: TimeInterval) -> String {
        let m = Int(s) / 60, d = m / 1440, h = (m % 1440) / 60
        return d > 0 ? "\(d) 天 \(h) 小時" : "\(h) 小時 \(m % 60) 分鐘"
    }
}
