import PikaRacoCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var state = appState
        ZStack {
            AuroraBackground(accentColors: appState.selectedSection.gradientColors)
            HStack(spacing: 0) {
                sidebarView.frame(width: 262)
                Rectangle().fill(colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight.opacity(0.8))
                    .frame(width: 1).ignoresSafeArea()
                VStack(spacing: 0) {
                    if let msg = appState.bannerMessage {
                        toastBanner(msg, isError: appState.bannerIsError).transition(.move(edge: .top).combined(with: .opacity))
                    }
                    detailView.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.bannerMessage)
            }
        }
        .sheet(item: $state.pendingCleanRequest) { req in
            CleanPreviewSheet(request: req).environment(appState)
        }
    }

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PikaRacoBrandBadge(size: 40, cornerRadius: 11)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("PikaRaco").font(.system(size: 16.5, weight: .bold, design: .rounded))
                        TagPill(text: "1.8", color: WashiPalette.aiIndigo)
                    }
                    Text("ピカラコ · Keep it pikapika.").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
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
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Image(systemName: "internaldrive").font(.caption)
                            .foregroundStyle(appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.tokiCoral : WashiPalette.aiIndigo)
                        Text("Macintosh HD").font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(Int(appState.metrics.diskUsageRatio * 100))%").font(.caption.weight(.bold).monospacedDigit())
                    }
                    CapsuleBar(ratio: appState.metrics.diskUsageRatio,
                               color: appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.tokiCoral : WashiPalette.aiIndigo)
                    HStack {
                        Text("可用 \(ByteFormat.string(from: appState.metrics.availableDiskBytes))").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("共 \(ByteFormat.string(from: appState.metrics.totalDiskBytes))").font(.caption2).foregroundStyle(.tertiary)
                    }
                }.glassCard(cornerRadius: 14, padding: 14)

                HStack(spacing: 4) {
                    ForEach(AppThemeMode.allCases) { mode in
                        Button { withAnimation(.easeInOut(duration: 0.22)) { appState.themeMode = mode } } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode.icon).font(.system(size: 10))
                                Text(mode == .light ? "和紙" : (mode == .dark ? "墨藍" : "自動")).font(.system(size: 11, weight: .medium))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background {
                                if appState.themeMode == mode {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight)
                                        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                                }
                            }
                            .foregroundStyle(appState.themeMode == mode ? .primary : .secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.padding(.horizontal, 16).padding(.bottom, 18)
        }.background(colorScheme == .dark ? WashiPalette.sumiSidebarDark : WashiPalette.washiSidebarLight)
    }

    private func groupLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 4)
    }

    private func row(_ section: SidebarSection) -> some View {
        SidebarNavItem(section: section, isSelected: appState.selectedSection == section, badge: badgeText(for: section)) {
            withAnimation(.easeOut(duration: 0.16)) { appState.selectedSection = section }
        }
    }

    private func toastBanner(_ message: String, isError: Bool) -> some View {
        let color = isError ? WashiPalette.anzuAmber : WashiPalette.matchaSage
        return HStack(spacing: 12) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(color)
            Text(message).font(.callout.weight(.medium)).lineLimit(2)
            Spacer()
            Button { appState.dismissBanner() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary) }.buttonStyle(.plain)
        }
        .padding(.horizontal, 18).padding(.vertical, 12).background(color.opacity(0.13))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(color.opacity(0.30), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.horizontal, 28).padding(.top, 18)
    }

    @ViewBuilder
    private var detailView: some View {
        switch appState.selectedSection {
        case .dashboard: DashboardView()
        case .systemJunk: SystemJunkView()
        case .developerJunk: DeveloperJunkView()
        case .loginItems: LoginItemsView()
        case .spaceLens: SpaceLensView()
        case .uninstaller: AppUninstallerView()
        case .defaultApps: DefaultAppsView()
        case .duplicates: DuplicateFinderView()
        case .systemMonitor: SystemMonitorView()
        }
    }

    private func badgeText(for section: SidebarSection) -> String? {
        let dupTotal = appState.duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableSize }
        return switch section {
        case .systemJunk: appState.systemJunkTotalReclaimable > 0 ? ByteFormat.string(from: appState.systemJunkTotalReclaimable) : nil
        case .developerJunk: appState.developerJunkTotalReclaimable > 0 ? ByteFormat.string(from: appState.developerJunkTotalReclaimable) : nil
        case .loginItems: appState.notInstalledBackgroundCount > 0 ? "\(appState.notInstalledBackgroundCount)" : nil
        case .duplicates: dupTotal > 0 ? ByteFormat.string(from: dupTotal) : nil
        case .uninstaller: appState.installedApps.isEmpty ? nil : "\(appState.installedApps.count)"
        case .systemMonitor: appState.highLoadWarning != nil ? "高負載" : nil
        default: nil
        }
    }
}

private struct SidebarNavItem: View {
    let section: SidebarSection; let isSelected: Bool; let badge: String?; let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let tone = section.primaryTone
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(section.linearGradient) : AnyShapeStyle(tone.opacity(colorScheme == .dark ? 0.16 : 0.11)))
                    Image(systemName: section.sfSymbol).font(.system(size: 13, weight: .medium)).foregroundStyle(isSelected ? .white : tone)
                }.frame(width: 28, height: 28)
                Text(section.rawValue).font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary).lineLimit(1)
                Spacer(minLength: 6)
                if let badge { TagPill(text: badge, color: isSelected ? tone : .secondary) }
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? (colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight)
                      : (isHovered ? (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035)) : .clear)))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight.opacity(0.9), lineWidth: 0.9)
                }
            }
        }.buttonStyle(.plain).onHover { isHovered = $0 }
    }
}
