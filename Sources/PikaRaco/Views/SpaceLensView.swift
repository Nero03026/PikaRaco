import PikaRacoCore
import SwiftUI

struct SpaceLensView: View {
    @Environment(AppState.self) private var appState; @State private var activeTab = 0
    private let colors = SidebarSection.spaceLens.gradientColors
    private let palette: [Color] = [WashiPalette.anzuAmber, WashiPalette.tokiCoral, WashiPalette.fujiViolet, WashiPalette.aiIndigo, WashiPalette.asagiTeal, WashiPalette.matchaSage, WashiPalette.anzuSoft]
    private var totalSize: Int64 { appState.spaceLensNodes.reduce(0) { saturatingAdd($0, $1.size) } }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(title: "空間透鏡與大檔案", subtitle: "視覺化分析各資料夾空間比例，或篩選出佔用空間的大型檔案與久未開啟的舊檔案", icon: SidebarSection.spaceLens.sfSymbol, colors: colors) {
                HStack(spacing: 6) { FilterChipPill(title: "空間透鏡", isSelected: activeTab == 0, color: WashiPalette.anzuAmber) { activeTab = 0 }; FilterChipPill(title: "大檔案與舊檔案", isSelected: activeTab == 1, color: WashiPalette.anzuAmber) { activeTab = 1 } }
            }
            if activeTab == 0 { spaceLensTab } else { largeFilesTab }
        }
    }

    private var spaceLensTab: some View {
        let busy = appState.isBusy(.spaceLens)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { Task { await appState.spaceLensGoBack() } } label: { Image(systemName: "chevron.left").font(.callout.weight(.semibold)) }.buttonStyle(.bordered).controlSize(.small).disabled(appState.spaceLensHistory.isEmpty || busy)
                HStack(spacing: 6) { Image(systemName: "folder.fill").foregroundStyle(WashiPalette.anzuAmber); Text(appState.spaceLensRootURL.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.head) }.padding(.horizontal, 12).padding(.vertical, 6).background(Color.secondary.opacity(0.10)).clipShape(Capsule())
                Spacer()
                Button("選擇資料夾") { if let f = appState.pickFolder(title: "選擇要分析的資料夾") { Task { await appState.scanSpaceLens(at: f, pushHistory: true) } } }.buttonStyle(.bordered).controlSize(.small)
                GlowActionButton(title: busy ? "分析中" : "掃描此層", icon: "arrow.clockwise", colors: colors, isLoading: busy, compact: true) { Task { await appState.scanSpaceLens() } }
            }.padding(.horizontal, 28).padding(.bottom, 16)
            if busy { ScanningOrbView(title: "正在平行計算資料夾空間分佈...", subtitle: appState.spaceLensRootURL.path, icon: SidebarSection.spaceLens.sfSymbol, colors: colors) }
            else if appState.spaceLensNodes.isEmpty { FeatureEmptyStateView(icon: SidebarSection.spaceLens.sfSymbol, title: "視覺化探索磁碟空間去向", description: "一眼看出哪個資料夾吃掉了最多容量，雙擊資料夾即可逐層深入檢查並安全移至垃圾桶。", buttonTitle: "分析個人專屬資料夾 (~)", colors: colors) { Task { await appState.scanSpaceLens(at: FileManager.default.homeDirectoryForCurrentUser) } } }
            else {
                ScrollView {
                    VStack(spacing: 16) {
                        let top = Array(appState.spaceLensNodes.prefix(6)), total = max(1, totalSize)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Text("此層總容量：\(ByteFormat.string(from: totalSize))").font(.callout.bold().monospacedDigit()); Spacer(); Text("共 \(appState.spaceLensNodes.count) 個項目 · 雙擊資料夾深入探索").font(.caption).foregroundStyle(.secondary) }
                            GeometryReader { g in HStack(spacing: 2.5) { ForEach(Array(top.enumerated()), id: \.element.id) { i, n in RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette[i % palette.count].gradient).frame(width: max(6, g.size.width * Double(n.size) / Double(total))) }; Spacer(minLength: 0) } }.frame(height: 12)
                            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { ForEach(Array(top.enumerated()), id: \.element.id) { i, n in HStack(spacing: 5) { Circle().fill(palette[i % palette.count]).frame(width: 7, height: 7); Text(n.name).font(.caption2.weight(.medium)).lineLimit(1); Text(ByteFormat.string(from: n.size)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary) } } } }
                        }.glassCard(cornerRadius: 15, padding: 14)
                        LazyVStack(spacing: 12) {
                            ForEach(Array(appState.spaceLensNodes.enumerated()), id: \.element.id) { idx, node in
                                let ratio = totalSize > 0 ? Double(node.size) / Double(totalSize) : 0, c = palette[idx % palette.count]
                                GlassRowCard(accent: c, cornerRadius: 13) {
                                    HStack(spacing: 12) {
                                        SoftIconBox(icon: node.isDirectory ? "folder.fill" : "doc.fill", color: c)
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack { Text(node.name).font(.callout.weight(.semibold)).lineLimit(1); if node.isDirectory { Text("\(node.itemCount) 項").font(.caption2).foregroundStyle(.secondary) }; Spacer(); Text(String(format: "%.1f%%", ratio * 100)).font(.caption.monospacedDigit()).foregroundStyle(.secondary); Text(ByteFormat.string(from: node.size)).font(.callout.weight(.bold).monospacedDigit()).frame(width: 84, alignment: .trailing) }
                                            CapsuleBar(ratio: ratio, color: c)
                                        }
                                        if node.isDirectory { Button { Task { await appState.scanSpaceLens(at: node.url, pushHistory: true) } } label: { Image(systemName: "chevron.right.circle.fill").foregroundStyle(c) }.buttonStyle(.borderless) }
                                        RevealButton(url: node.url); Button { appState.requestCleanSpaceNode(node) } label: { Image(systemName: "trash").foregroundStyle(WashiPalette.tokiCoral) }.buttonStyle(.borderless)
                                    }
                                }.contentShape(Rectangle()).onTapGesture(count: 2) { if node.isDirectory { Task { await appState.scanSpaceLens(at: node.url, pushHistory: true) } } }
                            }
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 26)
                }
            }
        }
    }

    private var largeFilesTab: some View {
        @Bindable var state = appState; let busy = appState.isBusy(.largeFiles), done = appState.isDone(.largeFiles)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { if let f = appState.pickFolder(title: "選擇要掃描大檔案的資料夾") { appState.largeFilesRootURL = f } } label: { Label("位置：\(appState.largeFilesRootURL.lastPathComponent)", systemImage: "folder.fill") }.buttonStyle(.bordered).controlSize(.small)
                Picker("大小", selection: $state.largeFileMinSizeMB) { Text("50 MB+").tag(50); Text("100 MB+").tag(100); Text("250 MB+").tag(250); Text("500 MB+").tag(500); Text("1 GB+").tag(1024) }.frame(width: 145)
                Picker("未存取", selection: $state.largeFileMinAgeDays) { Text("不限時間").tag(0); Text("30 天以上").tag(30); Text("90 天以上").tag(90); Text("180 天以上").tag(180); Text("1 年以上").tag(365) }.frame(width: 155)
                Spacer(); GlowActionButton(title: busy ? "掃描中" : "掃描大檔案", icon: "magnifyingglass", colors: colors, isLoading: busy, compact: true) { Task { await appState.scanLargeFiles() } }
            }.padding(.horizontal, 28).padding(.bottom, 16)
            if busy { ScanningOrbView(title: "正在尋找大型與久未存取的檔案...", subtitle: "篩選門檻：\(appState.largeFileMinSizeMB) MB 以上", icon: "doc.badge.clock.fill", colors: colors) }
            else if !done { FeatureEmptyStateView(icon: "doc.badge.clock.fill", title: "快速揪出佔空間的大檔案與舊檔案", description: "掃描影片、映像檔（.dmg / .iso）、壓縮檔或數月未開啟的檔案，預覽後安全移至垃圾桶。", buttonTitle: "開始掃描大檔案", colors: colors) { Task { await appState.scanLargeFiles() } } }
            else if appState.largeFiles.isEmpty { FeatureEmptyStateView(icon: "checkmark.seal.fill", title: "沒有符合條件的大檔案", description: "可調低大小門檻或更換資料夾。", buttonTitle: "重新掃描", colors: [WashiPalette.matchaSage, WashiPalette.matchaSoft]) { Task { await appState.scanLargeFiles() } } }
            else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(appState.largeFiles) { item in
                            GlassRowCard(isSelected: item.isSelected, accent: WashiPalette.anzuAmber, cornerRadius: 12) {
                                HStack(spacing: 12) {
                                    CircleCheckToggle(isOn: Binding(get: { item.isSelected }, set: { appState.setFlag(\.largeFiles, id: item.id, \.isSelected, $0) }), accent: WashiPalette.anzuAmber)
                                    TagPill(text: item.fileExtension.isEmpty ? "FILE" : String(item.fileExtension.uppercased().prefix(4)), color: WashiPalette.anzuAmber)
                                    VStack(alignment: .leading, spacing: 2) { Text(item.name).font(.callout.weight(.semibold)).lineLimit(1); Text(item.url.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                    Spacer(); Text("\(item.ageInDays) 天前").font(.caption).foregroundStyle(.secondary).frame(width: 68, alignment: .trailing); Text(ByteFormat.string(from: item.size)).font(.callout.weight(.bold).monospacedDigit()).frame(width: 84, alignment: .trailing); RevealButton(url: item.url)
                                }
                            }
                        }
                    }.padding(.horizontal, 28).padding(.vertical, 8)
                }
                FloatingActionDock {
                    Text("共找到 \(appState.largeFiles.count) 個符合條件的檔案").font(.caption).foregroundStyle(.secondary); Spacer()
                    Text("已選取：\(ByteFormat.string(from: appState.largeFilesSelectedSize))").font(.title3.bold().monospacedDigit())
                    GlowActionButton(title: "預覽並移至垃圾桶", icon: "trash.fill", colors: colors, isDisabled: appState.largeFilesSelectedSize == 0) { appState.requestCleanLargeFiles() }
                }
            }
        }
    }
}
