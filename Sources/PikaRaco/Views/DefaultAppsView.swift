import AppKit
import PikaRacoCore
import SwiftUI

struct DefaultAppsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var selectedGroup: FileTypeGroup?
    @State private var customExtInput = ""

    private let colors = SidebarSection.defaultApps.gradientColors

    private var filteredItems: [FileAssociationItem] {
        appState.fileAssociations.filter { item in
            if let g = selectedGroup, item.group != g { return false }
            guard !searchText.isEmpty else { return true }
            return item.fileExtension.localizedCaseInsensitiveContains(searchText)
                || item.displayDescription.localizedCaseInsensitiveContains(searchText)
                || item.utTypeIdentifier.localizedCaseInsensitiveContains(searchText)
                || (item.defaultAppName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: "預設開啟軟體管理",
                subtitle: "集中檢視與修改各類副檔名的 macOS 預設開啟軟體，支援「整組批次套用」與任意自訂副檔名",
                icon: SidebarSection.defaultApps.sfSymbol,
                colors: colors
            ) {
                SearchPillField(placeholder: "搜尋副檔名或軟體...", text: $searchText)
                    .frame(width: 200)

                GlowActionButton(
                    title: appState.isScanningAssociations ? "讀取中" : "重新讀取",
                    icon: "arrow.clockwise",
                    colors: colors,
                    isLoading: appState.isScanningAssociations,
                    compact: true
                ) {
                    Task { await appState.scanDefaultApps() }
                }
            }

            // Custom Extension Bar + Category Filter Pills
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    SearchPillField(placeholder: "輸入自訂副檔名（例如 toml、env、php）...", text: $customExtInput)
                        .frame(maxWidth: 320)
                        .onSubmit { submitCustomExtension() }

                    Button("加入查詢") { submitCustomExtension() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(customExtInput.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button {
                        Task { await appState.pickFileAndInspectExtension() }
                    } label: {
                        Label("從檔案偵測副檔名", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    if let group = selectedGroup, !filteredItems.isEmpty {
                        GlowActionButton(
                            title: "整組「\(group.rawValue)」統一套用軟體",
                            icon: "wand.and.stars",
                            colors: [colorForGroup(group), WashiPalette.aiIndigo],
                            isLoading: appState.isUpdatingAssociation,
                            compact: true
                        ) {
                            if let appURL = appState.pickApplicationBundle(title: "選擇要套用到整個「\(group.rawValue)」分類的預設軟體") {
                                Task { await appState.batchSetDefaultApp(appURL, for: group) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 28)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        FilterChipPill(
                            title: "全部 (\(appState.fileAssociations.count))",
                            isSelected: selectedGroup == nil,
                            color: WashiPalette.aiIndigo
                        ) { selectedGroup = nil }

                        ForEach(FileTypeGroup.allCases) { group in
                            let count = appState.fileAssociations.filter { $0.group == group }.count
                            if count > 0 || group != .custom {
                                FilterChipPill(
                                    title: "\(group.rawValue) (\(count))",
                                    isSelected: selectedGroup == group,
                                    color: colorForGroup(group)
                                ) { selectedGroup = group }
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                }
            }
            .padding(.bottom, 16)

            if appState.isScanningAssociations && !appState.hasScannedAssociations {
                ScanningOrbView(
                    title: "正在讀取系統檔案關聯設定...",
                    subtitle: "查詢 macOS LaunchServices 預設應用程式",
                    icon: SidebarSection.defaultApps.sfSymbol,
                    colors: colors
                )
            } else if filteredItems.isEmpty {
                FeatureEmptyStateView(
                    icon: SidebarSection.defaultApps.sfSymbol,
                    title: "沒有符合條件的副檔名",
                    description: "可以在上方輸入任意副檔名（例如 `md`、`toml`、`mkv`）或點「從檔案偵測副檔名」立即加入管理。",
                    buttonTitle: "讀取常見格式清單",
                    colors: colors
                ) {
                    selectedGroup = nil
                    searchText = ""
                    Task { await appState.scanDefaultApps() }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredItems) { item in
                            associationCard(item)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 8)
                    .padding(.bottom, 22)
                }
            }
        }
        .task {
            if !appState.hasScannedAssociations {
                await appState.scanDefaultApps()
            }
        }
    }

    private func associationCard(_ item: FileAssociationItem) -> some View {
        let tone = colorForGroup(item.group)
        return GlassRowCard(accent: tone, cornerRadius: 14) {
            HStack(spacing: 16) {
                // Extension Seal Badge
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(tone.opacity(0.14))
                    Text(".\(item.fileExtension.uppercased())")
                        .font(.system(size: item.fileExtension.count > 4 ? 10 : 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(tone)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 4)
                }
                .frame(width: 58, height: 38)

                // Description & UTType
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.displayDescription)
                            .font(.callout.weight(.semibold))
                        TagPill(text: item.group.rawValue, color: tone)
                    }
                    Text(item.utTypeIdentifier)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                // Current Default App Display
                HStack(spacing: 8) {
                    if let defURL = item.defaultAppURL {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: defURL.path))
                            .resizable()
                            .frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "questionmark.app.dashed")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }

                    // Native App Switcher Menu
                    Menu {
                        if !item.candidateAppURLs.isEmpty {
                            Section("建議開啟此格式的已安裝軟體") {
                                ForEach(item.candidateAppURLs, id: \.self) { appURL in
                                    Button {
                                        Task { await appState.setDefaultApp(appURL, for: item) }
                                    } label: {
                                        let name = DefaultAppsService.appDisplayName(for: appURL)
                                        if appURL == item.defaultAppURL {
                                            Label("\(name)（目前預設）", systemImage: "checkmark")
                                        } else {
                                            Text(name)
                                        }
                                    }
                                }
                            }
                            Divider()
                        }

                        Button {
                            if let chosen = appState.pickApplicationBundle(title: "為 .\(item.fileExtension) 選擇預設開啟軟體") {
                                Task { await appState.setDefaultApp(chosen, for: item) }
                            }
                        } label: {
                            Label("選擇其他應用程式 (.app)⋯", systemImage: "folder.badge.plus")
                        }

                        if let defURL = item.defaultAppURL {
                            Divider()
                            Button {
                                appState.revealInFinder(defURL)
                            } label: {
                                Label("在 Finder 中顯示目前軟體", systemImage: "magnifyingglass")
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.defaultAppName ?? "尚未指定")
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(minWidth: 150, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .disabled(appState.isUpdatingAssociation)
                }
            }
        }
    }

    private func submitCustomExtension() {
        let input = customExtInput
        customExtInput = ""
        Task {
            await appState.addCustomExtension(input)
            if let norm = DefaultAppsService.normalizeExtension(input) {
                searchText = norm
                selectedGroup = nil
            }
        }
    }

    private func colorForGroup(_ group: FileTypeGroup) -> Color {
        switch group {
        case .code: WashiPalette.fujiViolet
        case .documents: WashiPalette.aiIndigo
        case .video: WashiPalette.tokiCoral
        case .audio: WashiPalette.anzuAmber
        case .images: WashiPalette.asagiTeal
        case .archives: WashiPalette.matchaSage
        case .custom: WashiPalette.aiIndigoSoft
        }
    }
}
