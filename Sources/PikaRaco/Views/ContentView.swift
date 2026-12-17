import PikaRacoCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    var body: some View {
        @Bindable var state = appState
        ZStack {
            AuroraBackground(accentColors: appState.selectedSection.gradientColors)
            HStack(spacing: 0) {
                sidebarView.frame(width: 262)
                Rectangle().fill(WashiPalette.border).frame(width: 1).ignoresSafeArea()
                VStack(spacing: 0) {
                    if let msg = appState.bannerMessage { toastBanner(msg, isError: appState.bannerIsError).transition(.move(edge: .top).combined(with: .opacity)) }
                    detailView.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.bannerMessage)
            }
        }.sheet(item: $state.pendingCleanRequest) { CleanPreviewSheet(request: $0).environment(appState) }
    }

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PikaRacoBrandBadge(size: 40, cornerRadius: 11)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text("PikaRaco").font(.system(size: 16.5, weight: .bold, design: .rounded)); TagPill(text: "1.8", color: WashiPalette.aiIndigo) }
                    Text("ピカラコ · Keep it pikapika.").font(.caption2).foregroundStyle(.secondary)
                }; Spacer()
            }.padding(.horizontal, 20).padding(.top, 38).padding(.bottom, 22)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    groupLabel("日常整理"); row(.dashboard); row(.systemJunk); row(.developerJunk)
                    groupLabel("系統與應用程式").padding(.top, 16); row(.loginItems); row(.uninstaller); row(.defaultApps)
                    groupLabel("空間探索與監控").padding(.top, 16); row(.spaceLens); row(.duplicates); row(.systemMonitor)
                }.padding(.horizontal, 14).padding(.bottom, 12)
            }
            Spacer(minLength: 10)
            VStack(spacing: 12) {
                let high = appState.metrics.diskUsageRatio > 0.85
                VStack(alignment: .leading, spacing: 9) {
                    HStack { Image(systemName: "internaldrive").font(.caption).foregroundStyle(high ? WashiPalette.tokiCoral : WashiPalette.aiIndigo); Text("Macintosh HD").font(.caption.weight(.semibold)); Spacer(); Text("\(Int(appState.metrics.diskUsageRatio * 100))%").font(.caption.weight(.bold).monospacedDigit()) }
                    CapsuleBar(ratio: appState.metrics.diskUsageRatio, color: high ? WashiPalette.tokiCoral : WashiPalette.aiIndigo)
                    HStack { Text("可用 \(ByteFormat.string(from: appState.metrics.availableDiskBytes))").font(.caption2).foregroundStyle(.secondary); Spacer(); Text("共 \(ByteFormat.string(from: appState.metrics.totalDiskBytes))").font(.caption2).foregroundStyle(.tertiary) }
                }.glassCard(cornerRadius: 14, padding: 14)
                HStack(spacing: 4) {
                    ForEach(AppThemeMode.allCases) { m in
                        Button { withAnimation(.easeInOut(duration: 0.22)) { appState.themeMode = m } } label: {
                            HStack(spacing: 4) { Image(systemName: m.icon).font(.system(size: 10)); Text(m.shortLabel).font(.system(size: 11, weight: .medium)) }.frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background { if appState.themeMode == m { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(WashiPalette.card).shadow(color: .black.opacity(0.06), radius: 3, y: 1) } }
                                .foregroundStyle(appState.themeMode == m ? .primary : .secondary)
                        }.buttonStyle(.plain)
                    }
                }.padding(4).background(Color.secondary.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.padding(.horizontal, 16).padding(.bottom, 18)
        }.background(WashiPalette.sidebar)
    }

    private func groupLabel(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 4) }
    private func row(_ s: SidebarSection) -> some View { SidebarNavItem(section: s, isSelected: appState.selectedSection == s, badge: badgeText(for: s)) { withAnimation(.easeOut(duration: 0.16)) { appState.selectedSection = s } } }
    private func toastBanner(_ msg: String, isError: Bool) -> some View {
        let c = isError ? WashiPalette.anzuAmber : WashiPalette.matchaSage
        return HStack(spacing: 12) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(c); Text(msg).font(.callout.weight(.medium)).lineLimit(2); Spacer()
            Button { appState.dismissBanner() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary) }.buttonStyle(.plain)
        }.padding(.horizontal, 18).padding(.vertical, 12).background(c.opacity(0.13)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(c.opacity(0.30), lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.horizontal, 28).padding(.top, 18)
    }
    @ViewBuilder private var detailView: some View {
        switch appState.selectedSection {
        case .dashboard: DashboardView(); case .systemJunk: JunkCleanView(mode: .system); case .developerJunk: JunkCleanView(mode: .developer)
        case .loginItems: LoginItemsView(); case .spaceLens: SpaceLensView(); case .uninstaller: AppUninstallerView()
        case .defaultApps: DefaultAppsView(); case .duplicates: DuplicateFinderView(); case .systemMonitor: SystemMonitorView()
        }
    }
    private func badgeText(for s: SidebarSection) -> String? {
        let dup = appState.duplicateGroups.reduce(Int64(0)) { saturatingAdd($0, $1.reclaimableSize) }
        switch s {
        case .systemJunk: return appState.systemJunkTotalReclaimable > 0 ? ByteFormat.string(from: appState.systemJunkTotalReclaimable) : nil
        case .developerJunk: return appState.developerJunkTotalReclaimable > 0 ? ByteFormat.string(from: appState.developerJunkTotalReclaimable) : nil
        case .loginItems: return appState.notInstalledBackgroundCount > 0 ? "\(appState.notInstalledBackgroundCount)" : nil
        case .duplicates: return dup > 0 ? ByteFormat.string(from: dup) : nil
        case .uninstaller: return appState.installedApps.isEmpty ? nil : "\(appState.installedApps.count)"
        case .systemMonitor: return appState.highLoadWarning != nil ? "高負載" : nil
        default: return nil
        }
    }
}

private struct SidebarNavItem: View {
    let section: SidebarSection; let isSelected: Bool; let badge: String?; let action: () -> Void; @State private var isHovered = false
    var body: some View {
        let tone = section.primaryTone
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack { RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(isSelected ? AnyShapeStyle(section.linearGradient) : AnyShapeStyle(tone.opacity(0.13))); Image(systemName: section.sfSymbol).font(.system(size: 13, weight: .medium)).foregroundStyle(isSelected ? .white : tone) }.frame(width: 28, height: 28)
                Text(section.rawValue).font(.system(size: 13.5, weight: isSelected ? .semibold : .medium)).foregroundStyle(isSelected ? .primary : .secondary).lineLimit(1)
                Spacer(minLength: 6); if let badge { TagPill(text: badge, color: isSelected ? tone : .secondary) }
            }.padding(.horizontal, 11).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isSelected ? WashiPalette.card : (isHovered ? Color.secondary.opacity(0.06) : .clear)))
                .overlay { if isSelected { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(WashiPalette.border, lineWidth: 0.9) } }
        }.buttonStyle(.plain).onHover { isHovered = $0 }
    }
}

struct CleanPreviewSheet: View {
    @Environment(AppState.self) private var appState; let request: PendingCleanRequest
    var body: some View {
        ZStack {
            AuroraBackground(accentColors: [WashiPalette.aiIndigo, WashiPalette.matchaSage])
            VStack(spacing: 0) {
                HStack(spacing: 16) { GradientIconBadge(icon: "trash", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], size: 46, cornerRadius: 13); VStack(alignment: .leading, spacing: 4) { Text(request.title).font(.title3.bold()); Text("共 \(request.targets.count) 個項目 · 預計釋放 \(ByteFormat.string(from: request.totalSize))").font(.callout).foregroundStyle(.secondary) }; Spacer() }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) { Image(systemName: "checkmark.shield.fill").foregroundStyle(WashiPalette.matchaSage).font(.title3); Text("安全保證：所有項目只會**移至系統垃圾桶**，不會直接永久刪除，隨時可從垃圾桶還原。").font(.callout); Spacer() }
                    if !request.appsToQuitBeforeClean.isEmpty { Text("• 偵測到 \(request.appsToQuitBeforeClean.count) 套執行中的軟體，確認後將先自動關閉再移至垃圾桶。").font(.caption).foregroundStyle(.secondary) }
                    if request.mayRequireAdmin { Text("• 部分位於 `/Applications` 或 `/Library/Launch*` 的項目可能需要輸入 macOS 密碼 / Touch ID 授權。").font(.caption).foregroundStyle(.secondary) }
                }.padding(14).background(WashiPalette.matchaSage.opacity(0.10)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(WashiPalette.matchaSage.opacity(0.28), lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.horizontal, 24).padding(.bottom, 16)
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(request.targets) { t in
                            GlassRowCard(cornerRadius: 12) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) { HStack(spacing: 8) { Text(t.name).font(.callout.weight(.semibold)).lineLimit(1); TagPill(text: t.categoryLabel, color: WashiPalette.aiIndigo) }; Text(t.url.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                    Spacer(); Text(ByteFormat.string(from: t.size)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary); RevealButton(url: t.url)
                                }
                            }
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 6)
                }.frame(minHeight: 240, maxHeight: 360)
                HStack(spacing: 14) {
                    Button("取消") { appState.pendingCleanRequest = nil }.buttonStyle(.bordered).controlSize(.large).keyboardShortcut(.cancelAction).disabled(appState.isCleaning); Spacer()
                    if appState.isCleaning { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在安全移至垃圾桶...").font(.callout).foregroundStyle(.secondary) } }
                    GlowActionButton(title: "確認移至垃圾桶 (\(ByteFormat.string(from: request.totalSize)))", icon: "trash.fill", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], isLoading: appState.isCleaning) { Task { await appState.executePendingClean() } }.keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 24).padding(.vertical, 18)
            }
        }.frame(width: 680)
    }
}
