import PikaRacoCore
import SwiftUI

struct LoginItemsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""; @State private var filterRec: RemovalRecommendation?; @State private var showResetBTM = false
    private var filtered: [BackgroundLoginItem] {
        appState.backgroundItems.filter { i in
            if let r = filterRec, i.recommendation != r { return false }
            return searchText.isEmpty || i.friendlyName.localizedCaseInsensitiveContains(searchText) || i.label.localizedCaseInsensitiveContains(searchText) || (i.systemSettingsName?.localizedCaseInsensitiveContains(searchText) ?? false) || (i.executablePath?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        let colors = SidebarSection.loginItems.gradientColors, busy = appState.isBusy(.bg), done = appState.isDone(.bg)
        VStack(spacing: 0) {
            ModuleHeaderBar(title: "登入項目與背景活動", subtitle: "辨識背景服務身分（php-fpm / mysql / OpenVPN / Docker），提供白話移除建議、即時暫停與幽靈紀錄清理", icon: SidebarSection.loginItems.sfSymbol, colors: colors) {
                SearchPillField(placeholder: "搜尋 php-fpm、mysql...", text: $searchText).frame(width: 190)
                Button { appState.openLoginItemsSettings() } label: { Label("系統設定", systemImage: "gearshape") }.buttonStyle(.bordered).controlSize(.small)
                GlowActionButton(title: busy ? "分析中" : "掃描背景項目", icon: "arrow.clockwise", colors: colors, isLoading: busy, compact: true) { Task { await appState.scanBackgroundItems() } }
            }
            if done {
                HStack(spacing: 10) {
                    FilterChipPill(title: "全部 (\(appState.backgroundItems.count))", isSelected: filterRec == nil, color: WashiPalette.aiIndigo) { filterRec = nil }
                    ForEach(RemovalRecommendation.allCases, id: \.self) { r in FilterChipPill(title: "\(r.rawValue) (\(appState.backgroundItems.filter { $0.recommendation == r }.count))", isSelected: filterRec == r, color: recColor(r)) { filterRec = r } }
                    Spacer()
                }.padding(.horizontal, 28).padding(.bottom, 16)
            }
            if busy { ScanningOrbView(title: "正在分析登入項目與 BTM 系統資料庫...", subtitle: "比對 LaunchAgents、LaunchDaemons、Homebrew 與已安裝軟體", icon: SidebarSection.loginItems.sfSymbol, colors: colors) }
            else if !done { FeatureEmptyStateView(icon: SidebarSection.loginItems.sfSymbol, title: "一眼看懂哪些背景項目能移除", description: "逐項標示「可以安全移除 / 沒在用可移除 / 建議保留」、即時 RAM/CPU 消耗，並支援一鍵暫停服務或清除已刪除軟體幽靈紀錄。", buttonTitle: "開始分析背景活動", colors: colors) { Task { await appState.scanBackgroundItems() } } }
            else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if !appState.staleBTMItems.isEmpty { staleBTMCard }
                        if filtered.isEmpty { VStack(spacing: 12) { Image(systemName: "checkmark.shield.fill").font(.system(size: 36)).foregroundStyle(WashiPalette.matchaSage); Text("此分類下沒有背景項目").font(.headline) }.frame(maxWidth: .infinity).padding(.vertical, 60) }
                        else { ForEach(filtered) { itemCard($0) } }
                    }.padding(.horizontal, 28).padding(.vertical, 10)
                }
            }
            if done && !appState.backgroundItems.isEmpty {
                FloatingActionDock {
                    Button("全選「可以安全移除」") { for i in appState.backgroundItems.indices { appState.backgroundItems[i].isSelected = appState.backgroundItems[i].recommendation == .safeToRemove } }.buttonStyle(.bordered).controlSize(.small)
                    Button("取消全選") { for i in appState.backgroundItems.indices { appState.backgroundItems[i].isSelected = false } }.buttonStyle(.bordered).controlSize(.small)
                    Spacer(); Text("已選取 \(appState.selectedBackgroundItems.count) 個項目").font(.headline.monospacedDigit())
                    GlowActionButton(title: "預覽卸載並移至垃圾桶", icon: "trash.fill", colors: colors, isDisabled: appState.selectedBackgroundItems.isEmpty) { appState.requestRemoveBackgroundItems() }
                }
            }
        }
        .alert("重建 macOS 背景項目資料庫？", isPresented: $showResetBTM) { Button("取消", role: .cancel) {}; Button("確認重建 (系統授權)", role: .destructive) { Task { await appState.resetMacOSBTMDatabase() } } } message: { Text("將執行 Apple 內建指令 `sfltool resetbtm`（系統彈出 Touch ID / 密碼授權）清除已刪除軟體的幽靈紀錄。\n\n提醒：若有軟體在垃圾桶請先清空，執行後建議重新開機。") }
    }

    private var staleBTMCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconBadge(icon: "exclamationmark.octagon.fill", colors: [WashiPalette.tokiCoral, WashiPalette.anzuAmber], size: 38, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) { Text("偵測到 \(appState.staleBTMItems.count) 個「已刪除軟體」卡在 macOS 背景資料庫").font(.callout.bold()); Text("若軟體仍在垃圾桶請先清空，再點擊「清除幽靈項目」重建系統清單。").font(.caption).foregroundStyle(.secondary) }; Spacer()
                if appState.staleBTMItems.contains(where: { $0.reason == .appInTrash }) { Button("開啟垃圾桶") { appState.openTrashInFinder() }.buttonStyle(.bordered).controlSize(.small) }
                GlowActionButton(title: "清除幽靈項目", icon: "arrow.triangle.2.circlepath", colors: [WashiPalette.tokiCoral, WashiPalette.anzuAmber], isLoading: appState.isBusy(.btmReset), compact: true) { showResetBTM = true }
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(appState.staleBTMItems) { g in
                    let c = g.reason == .appInTrash ? WashiPalette.anzuAmber : WashiPalette.tokiCoral
                    HStack(spacing: 8) { Image(systemName: g.reason == .appInTrash ? "trash.fill" : "xmark.octagon.fill").font(.caption).foregroundStyle(c); Text(g.name).font(.callout.weight(.semibold)); TagPill(text: g.reason.rawValue, color: c); Text(g.urlPath).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle); Spacer() }
                }
            }.padding(10).background(Color.black.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.glassCard(cornerRadius: 15, padding: 14, highlight: WashiPalette.tokiCoral)
    }

    private func itemCard(_ item: BackgroundLoginItem) -> some View {
        let accent = recColor(item.recommendation)
        return GlassRowCard(isSelected: item.isSelected, accent: accent, cornerRadius: 14) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(accent.gradient).frame(width: 3.5).padding(.vertical, 2)
                CircleCheckToggle(isOn: Binding(get: { item.isSelected }, set: { appState.setFlag(\.backgroundItems, id: item.id, \.isSelected, $0) }), accent: accent).padding(.top, 2)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(item.friendlyName).font(.callout.weight(.bold)).lineLimit(1); TagPill(text: item.recommendation.rawValue, color: accent)
                        if item.isRunning, let pid = item.pid { TagPill(text: item.memoryBytes > 0 ? "執行中 · \(ByteFormat.string(from: item.memoryBytes)) · \(String(format: "%.1f%%", item.cpuPercent))" : "執行中 (PID \(pid))", color: WashiPalette.matchaSage) } else { TagPill(text: "未在執行", color: .secondary) }
                        if let sys = item.systemSettingsName, !sys.isEmpty { TagPill(text: "系統顯示：\(sys)", color: WashiPalette.asagiTeal, monospaced: true) }
                        Spacer(minLength: 4)
                        if item.plistURL.pathExtension.lowercased() == "plist" && item.executableExists {
                            Button { Task { await appState.toggleBackgroundService(item) } } label: { if appState.togglingServiceID == item.id { ProgressView().controlSize(.mini) } else { Label(item.isRunning ? "暫停" : "啟動", systemImage: item.isRunning ? "pause.fill" : "play.fill").font(.caption2.weight(.semibold)) } }.buttonStyle(.bordered).controlSize(.mini).disabled(appState.togglingServiceID != nil)
                        }
                        RevealButton(url: item.plistURL)
                    }
                    VStack(alignment: .leading, spacing: 3) { Text(item.explanation).font(.caption.weight(.medium)); Text("移除影響：\(item.impactNote)").font(.caption2).foregroundStyle(.secondary) }.padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).background(accent.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    HStack(spacing: 6) {
                        Text(item.scope.requiresAdmin ? "\(item.scope.shortLabel) · 需管理員" : item.scope.shortLabel).font(.caption2).foregroundStyle(.secondary); Text("·").foregroundStyle(.tertiary); Text(item.label).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                        if let e = item.executablePath { Text("·").foregroundStyle(.tertiary); Text(e).font(.caption2.monospaced()).foregroundStyle(item.executableExists ? Color.secondary : Color.red).lineLimit(1).truncationMode(.middle) }
                    }
                }
            }
        }
    }
    private func recColor(_ r: RemovalRecommendation) -> Color { r == .safeToRemove ? WashiPalette.matchaSage : (r == .removableIfUnused ? WashiPalette.anzuAmber : WashiPalette.aiIndigo) }
}
