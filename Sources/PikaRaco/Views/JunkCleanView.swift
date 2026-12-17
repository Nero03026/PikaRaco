import AppKit
import PikaRacoCore
import SwiftUI

/// Unified view powering both SystemJunkView and DeveloperJunkView (eliminates ~270 lines of duplicate SwiftUI).
struct JunkCleanView: View {
    enum Mode { case system, developer }

    @Environment(AppState.self) private var appState
    let mode: Mode
    @State private var searchText = ""
    @State private var selectedCategory: JunkCategory?

    private var isDev: Bool { mode == .developer }
    private var section: SidebarSection { isDev ? .developerJunk : .systemJunk }
    private var items: [CleanItem] { isDev ? appState.developerJunkItems : appState.systemJunkItems }
    private var isScanning: Bool { isDev ? appState.isScanningDeveloperJunk : appState.isScanningSystemJunk }
    private var hasScanned: Bool { isDev ? appState.hasScannedDeveloperJunk : appState.hasScannedSystemJunk }
    private var selectedSize: Int64 { isDev ? appState.developerJunkSelectedSize : appState.systemJunkSelectedSize }

    private var filteredItems: [CleanItem] {
        items.filter { item in
            if !isDev, let cat = selectedCategory, item.category != cat { return false }
            guard !searchText.isEmpty else { return true }
            return item.name.localizedCaseInsensitiveContains(searchText)
                || item.category.rawValue.localizedCaseInsensitiveContains(searchText)
                || item.detail.localizedCaseInsensitiveContains(searchText)
                || item.url.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var categories: [JunkCategory] {
        let present = Set(items.map(\.category))
        return JunkCategory.allCases.filter { !$0.isDeveloperCategory && present.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: isDev ? "開發者檔案清理" : "系統與快取清理",
                subtitle: isDev ? "Xcode DerivedData / Archives、模擬器、Homebrew、npm / pnpm / Yarn、pip / uv、Cargo 與 Docker"
                                : "掃描使用者快取、主流瀏覽器暫存、應用程式日誌與系統當機報告",
                icon: section.sfSymbol,
                colors: section.gradientColors
            ) {
                SearchPillField(placeholder: isDev ? "篩選工具或專案..." : "搜尋快取或路徑...", text: $searchText).frame(width: 210)
                GlowActionButton(title: isScanning ? "掃描中" : (isDev ? "掃描開發環境" : "重新掃描"),
                                 icon: "arrow.clockwise", colors: section.gradientColors, isLoading: isScanning, compact: true) {
                    Task { isDev ? await appState.scanDeveloperJunk() : await appState.scanSystemJunk() }
                }
            }

            if !isDev && !categories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        FilterChipPill(title: "全部 (\(items.count))", isSelected: selectedCategory == nil, color: WashiPalette.asagiTeal) { selectedCategory = nil }
                        ForEach(categories) { cat in
                            FilterChipPill(title: "\(cat.rawValue) (\(items.filter { $0.category == cat }.count))",
                                           isSelected: selectedCategory == cat, color: WashiPalette.asagiTeal) { selectedCategory = cat }
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 16)
                }
            }

            if isScanning {
                ScanningOrbView(
                    title: isDev ? "正在掃描開發者快取與編譯產物..." : "正在掃描系統快取與日誌...",
                    subtitle: isDev ? "多核心平行檢查 Xcode、Homebrew、Node.js、Python、Rust、Go 與 Docker" : "多核心平行計算檔案大小，絕不修改任何系統資料",
                    icon: section.sfSymbol, colors: section.gradientColors
                )
            } else if !hasScanned {
                FeatureEmptyStateView(
                    icon: section.sfSymbol,
                    title: isDev ? "清理數十 GB 開發環境快取" : "釋放系統與瀏覽器快取空間",
                    description: isDev ? "專為 Mac 開發者設計：安全清理 Xcode DerivedData、套件快取與建置暫存；對 Docker 映像採唯讀安全檢視避免誤刪容器。"
                                       : "安全掃描 ~/Library/Caches、瀏覽器暫存、App 日誌與診斷報告。每個項目皆標示安全等級，確認預覽後移至垃圾桶。",
                    buttonTitle: isDev ? "開始掃描開發環境" : "開始安全掃描",
                    colors: section.gradientColors
                ) { Task { isDev ? await appState.scanDeveloperJunk() : await appState.scanSystemJunk() } }
            } else if filteredItems.isEmpty {
                FeatureEmptyStateView(
                    icon: "checkmark.seal.fill", title: "沒有符合條件的項目",
                    description: "你的系統非常清爽，或可調整搜尋／篩選條件。",
                    buttonTitle: "重新掃描", colors: [WashiPalette.matchaSage, WashiPalette.matchaSoft]
                ) { Task { isDev ? await appState.scanDeveloperJunk() : await appState.scanSystemJunk() } }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredItems) { item in rowCard(item) }
                    }.padding(.horizontal, 28).padding(.vertical, 10)
                }
            }

            if hasScanned && !items.isEmpty {
                FloatingActionDock {
                    Button(isDev ? "只選安全快取" : "全選安全項目") { selectSafeOnly() }.buttonStyle(.bordered).controlSize(.small)
                    Button("取消全選") { clearSelection() }.buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("預計安全釋放").font(.caption2).foregroundStyle(.secondary)
                        Text(ByteFormat.string(from: selectedSize)).font(.title3.bold().monospacedDigit())
                    }
                    GlowActionButton(title: "預覽並移至垃圾桶", icon: "trash.fill", colors: section.gradientColors, isDisabled: selectedSize == 0) {
                        isDev ? appState.requestCleanDeveloperJunk() : appState.requestCleanSystemJunk()
                    }
                }
            }
        }
    }

    private func rowCard(_ item: CleanItem) -> some View {
        let accent = accentColor(for: item.category)
        return GlassRowCard(isSelected: item.isSelected && !item.isReadOnlyHint, accent: accent) {
            HStack(spacing: 14) {
                if item.isReadOnlyHint {
                    Image(systemName: isDev ? "terminal.fill" : "info.circle.fill").font(.title3).foregroundStyle(WashiPalette.anzuAmber).frame(width: 22)
                } else {
                    CircleCheckToggle(isOn: Binding(
                        get: { item.isSelected },
                        set: { isDev ? appState.setDeveloperJunkSelected(id: item.id, isSelected: $0) : appState.setSystemJunkSelected(id: item.id, isSelected: $0) }
                    ), accent: accent)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.13))
                    Image(systemName: item.category.sfSymbol).font(.system(size: 14, weight: .medium)).foregroundStyle(accent)
                }.frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.name).font(.callout.weight(.semibold)).lineLimit(1)
                        SafetyBadge(level: item.safety)
                        if !isDev { Text(item.category.rawValue).font(.caption2).foregroundStyle(.secondary) }
                    }
                    Text(item.detail.isEmpty ? item.url.path : item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if isDev { Text(item.url.path).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
                }

                Spacer(minLength: 8)
                Text(ByteFormat.string(from: item.size)).font(.callout.weight(.bold).monospacedDigit())

                if item.category == .trash {
                    Button("開啟垃圾桶") { appState.openTrashInFinder() }.buttonStyle(.bordered).controlSize(.small)
                } else if item.category == .dockerInfo {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("docker system prune -a", forType: .string)
                        appState.showBanner("已複製 `docker system prune -a` 至剪貼簿，可於終端機安全釋放空間", isError: false)
                    } label: { Label("複製 prune 指令", systemImage: "doc.on.doc") }.buttonStyle(.bordered).controlSize(.small)
                } else {
                    Button { appState.revealInFinder(item.url) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }
                        .buttonStyle(.borderless).help("在 Finder 中顯示")
                }
            }
        }
    }

    private func selectSafeOnly() {
        if isDev {
            for i in appState.developerJunkItems.indices where !appState.developerJunkItems[i].isReadOnlyHint {
                appState.developerJunkItems[i].isSelected = (appState.developerJunkItems[i].safety == .safe)
            }
        } else {
            for i in appState.systemJunkItems.indices where !appState.systemJunkItems[i].isReadOnlyHint {
                appState.systemJunkItems[i].isSelected = (appState.systemJunkItems[i].safety == .safe)
            }
        }
    }

    private func clearSelection() {
        if isDev { for i in appState.developerJunkItems.indices { appState.developerJunkItems[i].isSelected = false } }
        else { for i in appState.systemJunkItems.indices { appState.systemJunkItems[i].isSelected = false } }
    }

    private func accentColor(for cat: JunkCategory) -> Color {
        switch cat {
        case .xcodeDerivedData, .xcodeArchives, .simulatorCaches: WashiPalette.aiIndigo
        case .homebrew: WashiPalette.anzuAmber
        case .nodeJS: WashiPalette.matchaSage
        case .python: WashiPalette.asagiTeal
        case .cocoaPodsAndSPM: WashiPalette.tokiCoral
        case .rustAndGo: WashiPalette.fujiViolet
        case .dockerInfo: WashiPalette.asagiSoft
        default: WashiPalette.asagiTeal
        }
    }
}

struct SystemJunkView: View { var body: some View { JunkCleanView(mode: .system) } }
struct DeveloperJunkView: View { var body: some View { JunkCleanView(mode: .developer) } }
