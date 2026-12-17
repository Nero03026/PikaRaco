import AppKit
import PikaRacoCore
import SwiftUI

struct MenuBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            AuroraBackground(accentColors: [WashiPalette.aiIndigo, WashiPalette.matchaSage])
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    PikaRacoBrandBadge(size: 32, cornerRadius: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("PikaRaco").font(.callout.bold())
                        Text("Keep it pikapika · 即時守護").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    TagPill(text: "LIVE", color: WashiPalette.matchaSage)
                }

                HStack(spacing: 14) {
                    RingGaugeView(progress: appState.metrics.diskUsageRatio, title: "磁碟", valueText: "\(Int(appState.metrics.diskUsageRatio * 100))%",
                                  color: appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.tokiCoral : WashiPalette.aiIndigo, secondaryColor: WashiPalette.asagiSoft, size: 78, lineWidth: 7)
                    RingGaugeView(progress: appState.metrics.memoryUsageRatio, title: "記憶體", valueText: "\(Int(appState.metrics.memoryUsageRatio * 100))%",
                                  color: WashiPalette.fujiViolet, secondaryColor: WashiPalette.fujiSoft, size: 78, lineWidth: 7)
                    RingGaugeView(progress: appState.metrics.cpuUsagePercent / 100, title: "CPU", valueText: "\(Int(appState.metrics.cpuUsagePercent))%",
                                  color: WashiPalette.matchaSage, secondaryColor: WashiPalette.matchaSoft, size: 78, lineWidth: 7)
                }.frame(maxWidth: .infinity).glassCard(cornerRadius: 15, padding: 14)

                if let warning = appState.highLoadWarning {
                    Button { appState.selectedSection = .systemMonitor; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(WashiPalette.tokiCoral)
                            Text(warning).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                            Spacer(); Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }.padding(10).background(WashiPalette.tokiCoral.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(WashiPalette.tokiCoral.opacity(0.32), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }.buttonStyle(.plain)
                }

                VStack(spacing: 8) {
                    row("internaldrive", "磁碟可用空間", ByteFormat.string(from: appState.metrics.availableDiskBytes))
                    row("memorychip", "記憶體壓力 / Swap", "\(appState.metrics.memoryPressure.rawValue) · \(ByteFormat.string(from: Int64(appState.metrics.swapUsedBytes)))")
                    row("trash", "垃圾桶大小", ByteFormat.string(from: appState.trashSizeBytes))
                }.glassCard(cornerRadius: 14, padding: 12)

                VStack(spacing: 10) {
                    GlowActionButton(title: "開啟 PikaRaco 主視窗", icon: "macwindow", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal]) {
                        openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true)
                    }.frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        Button { appState.openTrashInFinder() } label: { Label("開啟垃圾桶", systemImage: "trash").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                        Button("結束") { NSApp.terminate(nil) }.buttonStyle(.bordered)
                    }
                }
            }.padding(18)
        }.frame(width: 318)
    }

    private func row(_ icon: String, _ label: String, _ val: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.caption2).foregroundStyle(.secondary).frame(width: 15)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(val).font(.caption.weight(.semibold).monospacedDigit())
        }
    }
}
