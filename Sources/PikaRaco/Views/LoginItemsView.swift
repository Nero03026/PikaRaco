import PikaRacoCore
import SwiftUI

struct LoginItemsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var filterMode: FilterMode = .all
    @State private var showResetBTMAlert = false

    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部", safeToRemove = "可以安全移除", removableIfUnused = "沒在用可移除", keepRecommended = "建議保留"
        var id: String { rawValue }
    }

    private var filteredItems: [BackgroundLoginItem] {
        appState.backgroundItems.filter { item in
            switch filterMode {
            case .all: break
            case .safeToRemove: guard item.recommendation == .safeToRemove else { return false }
            case .removableIfUnused: guard item.recommendation == .removableIfUnused else { return false }
            case .keepRecommended: guard item.recommendation == .keepRecommended else { return false }
            }
            guard !searchText.isEmpty else { return true }
            return item.friendlyName.localizedCaseInsensitiveContains(searchText)
                || item.label.localizedCaseInsensitiveContains(searchText)
                || (item.systemSettingsName?.localizedCaseInsensitiveContains(searchText) ?? false)
                || (item.executablePath?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: "登入項目與背景活動",
                subtitle: "辨識背景服務身分（php-fpm / mysql / OpenVPN / Docker），提供白話移除建議、即時暫停與幽靈紀錄清理",
                icon: SidebarSection.loginItems.sfSymbol, colors: SidebarSection.loginItems.gradientColors
            ) {
                SearchPillField(placeholder: "搜尋 php-fpm、mysql...", text: $searchText).frame(width: 190)
                Button { appState.openLoginItemsSettings() } label: { Label("系統設定", systemImage: "gearshape") }
                    .buttonStyle(.bordered).controlSize(.small)
                GlowActionButton(title: appState.isScanningBackgroundItems ? "分析中" : "掃描背景項目",
                                 icon: "arrow.clockwise", colors: SidebarSection.loginItems.gradientColors,
                                 isLoading: appState.isScanningBackgroundItems, compact: true) {
                    Task { await appState.scanBackgroundItems() }
                }
            }

            if appState.hasScannedBackgroundItems {
                HStack(spacing: 10) {
                    ForEach(FilterMode.allCases) { m in
                        FilterChipPill(title: "\(m.rawValue) (\(count(m)))", isSelected: filterMode == m, color: color(m)) { filterMode = m }
                    }
                    Spacer()
                }.padding(.horizontal, 28).padding(.bottom, 16)
            }

            if appState.isScanningBackgroundItems {
                ScanningOrbView(title: "正在分析登入項目與 BTM 系統資料庫...", subtitle: "比對 LaunchAgents、LaunchDaemons、Homebrew 與已安裝軟體",
                                icon: SidebarSection.loginItems.sfSymbol, colors: SidebarSection.loginItems.gradientColors)
            } else if !appState.hasScannedBackgroundItems {
                FeatureEmptyStateView(
                    icon: SidebarSection.loginItems.sfSymbol, title: "一眼看懂哪些背景項目能移除",
                    description: "逐項標示「可以安全移除 / 沒在用可移除 / 建議保留」、即時 RAM/CPU 消耗，並支援一鍵暫停服務或清除已刪除軟體幽靈紀錄。",
                    buttonTitle: "開始分析背景活動", colors: SidebarSection.loginItems.gradientColors
                ) { Task { await appState.scanBackgroundItems() } }
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if !appState.staleBTMItems.isEmpty { staleBTMCard }
                        if filteredItems.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "checkmark.shield.fill").font(.system(size: 36)).foregroundStyle(WashiPalette.matchaSage)
                                Text("此分類下沒有背景項目").font(.headline)
                            }.frame(maxWidth: .infinity).padding(.vertical, 60)
                        } else {
                            ForEach(filteredItems) { itemCard($0) }
                        }
                    }.padding(.horizontal, 28).padding(.vertical, 10)
                }
            }

            if appState.hasScannedBackgroundItems && !appState.backgroundItems.isEmpty {
                FloatingActionDock {
                    Button("全選「可以安全移除」") {
                        for i in appState.backgroundItems.indices {
                            appState.backgroundItems[i].isSelected = (appState.backgroundItems[i].recommendation == .safeToRemove)
                        }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button("取消全選") {
                        for i in appState.backgroundItems.indices { appState.backgroundItems[i].isSelected = false }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    Text("已選取 \(appState.selectedBackgroundItems.count) 個項目").font(.headline.monospacedDigit())
                    GlowActionButton(title: "預覽卸載並移至垃圾桶", icon: "trash.fill",
                                     colors: SidebarSection.loginItems.gradientColors, isDisabled: appState.selectedBackgroundItems.isEmpty) {
                        appState.requestRemoveBackgroundItems()
                    }
                }
            }
        }
        .alert("重建 macOS 背景項目資料庫？", isPresented: $showResetBTMAlert) {
            Button("取消", role: .cancel) {}
            Button("確認重建 (系統授權)", role: .destructive) { Task { await appState.resetMacOSBTMDatabase() } }
        } message: {
            Text("將執行 Apple 內建指令 `sfltool resetbtm`（系統彈出 Touch ID / 密碼授權）清除已刪除軟體的幽靈紀錄。\n\n提醒：若有軟體在垃圾桶請先清空，執行後建議重新開機。")
        }
    }

    private var staleBTMCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconBadge(icon: "exclamationmark.octagon.fill", colors: [WashiPalette.tokiCoral, WashiPalette.anzuAmber], size: 38, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text("偵測到 \(appState.staleBTMItems.count) 個「已刪除軟體」卡在 macOS 背景資料庫").font(.callout.bold())
                    Text("若軟體仍在垃圾桶請先清空，再點擊「清除幽靈項目」重建系統清單。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if appState.staleBTMItems.contains(where: { $0.reason == .appInTrash }) {
                    Button("開啟垃圾桶") { appState.openTrashInFinder() }.buttonStyle(.bordered).controlSize(.small)
                }
                GlowActionButton(title: "清除幽靈項目", icon: "arrow.triangle.2.circlepath",
                                 colors: [WashiPalette.tokiCoral, WashiPalette.anzuAmber], isLoading: appState.isResettingBTM, compact: true) {
                    showResetBTMAlert = true
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(appState.staleBTMItems) { ghost in
                    HStack(spacing: 8) {
                        Image(systemName: ghost.reason == .appInTrash ? "trash.fill" : "xmark.octagon.fill")
                            .font(.caption).foregroundStyle(ghost.reason == .appInTrash ? WashiPalette.anzuAmber : WashiPalette.tokiCoral)
                        Text(ghost.name).font(.callout.weight(.semibold))
                        TagPill(text: ghost.reason.rawValue, color: ghost.reason == .appInTrash ? WashiPalette.anzuAmber : WashiPalette.tokiCoral)
                        Text(ghost.urlPath).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                    }
                }
            }.padding(10).background(Color.black.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.glassCard(cornerRadius: 15, padding: 14, highlight: WashiPalette.tokiCoral)
    }

    private func itemCard(_ item: BackgroundLoginItem) -> some View {
        let accent = recColor(item.recommendation)
        return GlassRowCard(isSelected: item.isSelected, accent: accent, cornerRadius: 14) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(accent.gradient).frame(width: 3.5).padding(.vertical, 2)
                CircleCheckToggle(isOn: Binding(get: { item.isSelected }, set: { appState.setBackgroundItemSelected(id: item.id, isSelected: $0) }), accent: accent).padding(.top, 2)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(item.friendlyName).font(.callout.weight(.bold)).lineLimit(1)
                        TagPill(text: item.recommendation.rawValue, color: accent)
                        if item.isRunning, let pid = item.pid {
                            let label = item.memoryBytes > 0
                                ? "執行中 · \(ByteFormat.string(from: item.memoryBytes)) · \(String(format: "%.1f%%", item.cpuPercent))"
                                : "執行中 (PID \(pid))"
                            TagPill(text: label, color: WashiPalette.matchaSage)
                        } else {
                            TagPill(text: "未在執行", color: .secondary)
                        }
                        if let sys = item.systemSettingsName, !sys.isEmpty { TagPill(text: "系統顯示：\(sys)", color: WashiPalette.asagiTeal, monospaced: true) }
                        Spacer(minLength: 4)
                        if item.plistURL.pathExtension.lowercased() == "plist" && item.executableExists {
                            Button { Task { await appState.toggleBackgroundService(item) } } label: {
                                if appState.togglingServiceID == item.id { ProgressView().controlSize(.mini) }
                                else { Label(item.isRunning ? "暫停" : "啟動", systemImage: item.isRunning ? "pause.fill" : "play.fill").font(.caption2.weight(.semibold)) }
                            }.buttonStyle(.bordered).controlSize(.mini).disabled(appState.togglingServiceID != nil)
                        }
                        Button { appState.revealInFinder(item.plistURL) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.explanation).font(.caption.weight(.medium))
                        Text("移除影響：\(item.impactNote)").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                        .background(accent.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    HStack(spacing: 6) {
                        Text(item.scope.requiresAdmin ? "\(item.scope.shortLabel) · 需管理員" : item.scope.shortLabel).font(.caption2).foregroundStyle(.secondary)
                        Text("·").foregroundStyle(.tertiary)
                        Text(item.label).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                        if let exec = item.executablePath {
                            Text("·").foregroundStyle(.tertiary)
                            Text(exec).font(.caption2.monospaced()).foregroundStyle(item.executableExists ? Color.secondary : Color.red).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private func count(_ m: FilterMode) -> Int {
        switch m {
        case .all: appState.backgroundItems.count
        case .safeToRemove: appState.backgroundItems.filter { $0.recommendation == .safeToRemove }.count
        case .removableIfUnused: appState.backgroundItems.filter { $0.recommendation == .removableIfUnused }.count
        case .keepRecommended: appState.backgroundItems.filter { $0.recommendation == .keepRecommended }.count
        }
    }
    private func color(_ m: FilterMode) -> Color {
        switch m { case .all: WashiPalette.aiIndigo; case .safeToRemove: WashiPalette.matchaSage; case .removableIfUnused: WashiPalette.anzuAmber; case .keepRecommended: WashiPalette.asagiTeal }
    }
    private func recColor(_ r: RemovalRecommendation) -> Color {
        switch r { case .safeToRemove: WashiPalette.matchaSage; case .removableIfUnused: WashiPalette.anzuAmber; case .keepRecommended: WashiPalette.aiIndigo }
    }
}
