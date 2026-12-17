import AppKit
import PikaRacoCore
import SwiftUI

struct DefaultAppsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""; @State private var selectedGroup: FileTypeGroup?; @State private var customExtInput = ""
    private let colors = SidebarSection.defaultApps.gradientColors
    private var filtered: [FileAssociationItem] {
        appState.fileAssociations.filter { i in
            if let g = selectedGroup, i.group != g { return false }
            return searchText.isEmpty || i.fileExtension.localizedCaseInsensitiveContains(searchText) || i.displayDescription.localizedCaseInsensitiveContains(searchText) || i.utTypeIdentifier.localizedCaseInsensitiveContains(searchText) || (i.defaultAppName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        let busy = appState.isBusy(.defaultApps), done = appState.isDone(.defaultApps), updating = appState.isBusy(.assocUpdate)
        VStack(spacing: 0) {
            ModuleHeaderBar(title: "預設開啟軟體管理", subtitle: "集中檢視與修改各類副檔名的 macOS 預設開啟軟體，支援「整組批次套用」與任意自訂副檔名", icon: SidebarSection.defaultApps.sfSymbol, colors: colors) {
                SearchPillField(placeholder: "搜尋副檔名或軟體...", text: $searchText).frame(width: 200)
                GlowActionButton(title: busy ? "讀取中" : "重新讀取", icon: "arrow.clockwise", colors: colors, isLoading: busy, compact: true) { Task { await appState.scanDefaultApps() } }
            }
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    SearchPillField(placeholder: "輸入自訂副檔名（例如 toml、env、php）...", text: $customExtInput).frame(maxWidth: 320).onSubmit(submitCustom)
                    Button("加入查詢", action: submitCustom).buttonStyle(.bordered).controlSize(.small).disabled(customExtInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { Task { await appState.pickFileAndInspectExtension() } } label: { Label("從檔案偵測副檔名", systemImage: "doc.badge.plus") }.buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    if let g = selectedGroup, !filtered.isEmpty { GlowActionButton(title: "整組「\(g.rawValue)」統一套用軟體", icon: "wand.and.stars", colors: [color(g), WashiPalette.aiIndigo], isLoading: updating, compact: true) { if let u = appState.pickApplicationBundle(title: "選擇要套用到整個「\(g.rawValue)」分類的預設軟體") { Task { await appState.batchSetDefaultApp(u, for: g) } } } }
                }.padding(.horizontal, 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        FilterChipPill(title: "全部 (\(appState.fileAssociations.count))", isSelected: selectedGroup == nil, color: WashiPalette.aiIndigo) { selectedGroup = nil }
                        ForEach(FileTypeGroup.allCases) { g in let cnt = appState.fileAssociations.filter { $0.group == g }.count; if cnt > 0 || g != .custom { FilterChipPill(title: "\(g.rawValue) (\(cnt))", isSelected: selectedGroup == g, color: color(g)) { selectedGroup = g } } }
                    }.padding(.horizontal, 28)
                }
            }.padding(.bottom, 16)
            if busy && !done { ScanningOrbView(title: "正在讀取系統檔案關聯設定...", subtitle: "查詢 macOS LaunchServices 預設應用程式", icon: SidebarSection.defaultApps.sfSymbol, colors: colors) }
            else if filtered.isEmpty { FeatureEmptyStateView(icon: SidebarSection.defaultApps.sfSymbol, title: "沒有符合條件的副檔名", description: "可以在上方輸入任意副檔名（例如 `md`、`toml`、`mkv`）或點「從檔案偵測副檔名」立即加入管理。", buttonTitle: "讀取常見格式清單", colors: colors) { selectedGroup = nil; searchText = ""; Task { await appState.scanDefaultApps() } } }
            else { ScrollView { LazyVStack(spacing: 12) { ForEach(filtered) { card($0, updating: updating) } }.padding(.horizontal, 28).padding(.vertical, 8).padding(.bottom, 22) } }
        }.task { if !appState.isDone(.defaultApps) { await appState.scanDefaultApps() } }
    }

    private func card(_ item: FileAssociationItem, updating: Bool) -> some View {
        let tone = color(item.group)
        return GlassRowCard(accent: tone, cornerRadius: 14) {
            HStack(spacing: 16) {
                ZStack { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(tone.opacity(0.14)); Text(".\(item.fileExtension.uppercased())").font(.system(size: item.fileExtension.count > 4 ? 10 : 11.5, weight: .bold, design: .monospaced)).foregroundStyle(tone).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4) }.frame(width: 58, height: 38)
                VStack(alignment: .leading, spacing: 4) { HStack(spacing: 8) { Text(item.displayDescription).font(.callout.weight(.semibold)); TagPill(text: item.group.rawValue, color: tone) }; Text(item.utTypeIdentifier).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    if let u = item.defaultAppURL { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 24, height: 24) } else { Image(systemName: "questionmark.app.dashed").font(.title3).foregroundStyle(.secondary) }
                    Menu {
                        if !item.candidateAppURLs.isEmpty {
                            Section("建議開啟此格式的已安裝軟體") { ForEach(item.candidateAppURLs, id: \.self) { u in Button { Task { await appState.setDefaultApp(u, for: item) } } label: { let n = DefaultAppsService.appDisplayName(for: u); if u == item.defaultAppURL { Label("\(n)（目前預設）", systemImage: "checkmark") } else { Text(n) } } } }; Divider()
                        }
                        Button { if let u = appState.pickApplicationBundle(title: "為 .\(item.fileExtension) 選擇預設開啟軟體") { Task { await appState.setDefaultApp(u, for: item) } } } label: { Label("選擇其他應用程式 (.app)⋯", systemImage: "folder.badge.plus") }
                        if let u = item.defaultAppURL { Divider(); Button { appState.revealInFinder(u) } label: { Label("在 Finder 中顯示目前軟體", systemImage: "magnifyingglass") } }
                    } label: { HStack(spacing: 6) { Text(item.defaultAppName ?? "尚未指定").font(.callout.weight(.medium)).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary) }.frame(minWidth: 150, alignment: .leading) }.menuStyle(.borderedButton).disabled(updating)
                }
            }
        }
    }

    private func submitCustom() { let raw = customExtInput; customExtInput = ""; Task { await appState.addCustomExtension(raw); if let n = DefaultAppsService.normalizeExtension(raw) { searchText = n; selectedGroup = nil } } }
    private func color(_ g: FileTypeGroup) -> Color { switch g { case .code: WashiPalette.fujiViolet; case .documents: WashiPalette.aiIndigo; case .video: WashiPalette.tokiCoral; case .audio: WashiPalette.anzuAmber; case .images: WashiPalette.asagiTeal; case .archives: WashiPalette.matchaSage; case .custom: WashiPalette.aiIndigoSoft } }
}
