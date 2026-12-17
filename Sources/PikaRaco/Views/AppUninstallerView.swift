import AppKit
import PikaRacoCore
import SwiftUI

struct AppUninstallerView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""

    private let colors = SidebarSection.uninstaller.gradientColors
    private var filteredApps: [InstalledApp] {
        guard !searchText.isEmpty else { return appState.installedApps }
        return appState.installedApps.filter { $0.name.localizedCaseInsensitiveContains(searchText) || ($0.bundleIdentifier?.localizedCaseInsensitiveContains(searchText) ?? false) }
    }
    private var selectedApp: InstalledApp? { appState.selectedAppID.flatMap { id in appState.installedApps.first { $0.id == id } } }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: "刪除軟體與完整卸載",
                subtitle: "移除第三方軟體本體，並同步清除 ~/Library 設定、快取、沙盒容器與背景啟動服務",
                icon: SidebarSection.uninstaller.sfSymbol, colors: colors
            ) {
                SearchPillField(placeholder: "搜尋軟體名稱...", text: $searchText).frame(width: 210)
                GlowActionButton(title: appState.isScanningApps ? "掃描中" : "掃描軟體", icon: "arrow.clockwise",
                                 colors: colors, isLoading: appState.isScanningApps, compact: true) {
                    Task { await appState.scanInstalledApps() }
                }
            }

            if appState.isScanningApps {
                ScanningOrbView(title: "正在平行掃描已安裝軟體與關聯殘留檔...", subtitle: "檢查 /Applications、~/Library 與背景啟動項目",
                                icon: SidebarSection.uninstaller.sfSymbol, colors: colors)
            } else if !appState.hasScannedApps {
                FeatureEmptyStateView(
                    icon: SidebarSection.uninstaller.sfSymbol, title: "徹底刪除不需要的 Mac 軟體",
                    description: "支援單一或批次刪除軟體、自動關閉執行中的 App，並連同殘留設定與 LaunchAgents 一起移至垃圾桶。",
                    buttonTitle: "掃描已安裝軟體", colors: colors
                ) { Task { await appState.scanInstalledApps() } }
            } else {
                HStack(spacing: 20) {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(filteredApps) { app in
                                    GlassRowCard(isSelected: app.id == appState.selectedAppID, accent: WashiPalette.tokiCoral, cornerRadius: 14) {
                                        HStack(spacing: 12) {
                                            CircleCheckToggle(isOn: Binding(get: { app.isSelectedForBatchUninstall },
                                                                            set: { appState.setAppBatchSelected(appID: app.id, isSelected: $0) }),
                                                              accent: WashiPalette.tokiCoral)
                                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path)).resizable().frame(width: 34, height: 34)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 5) {
                                                    Text(app.name).font(.callout.weight(.semibold)).lineLimit(1)
                                                    if app.isRunning { Circle().fill(WashiPalette.matchaSage).frame(width: 6.5, height: 6.5) }
                                                }
                                                HStack(spacing: 5) {
                                                    Text(ByteFormat.string(from: app.totalSize)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                                    if !app.relatedFiles.isEmpty { Text("· \(app.relatedFiles.count) 殘留").font(.caption2.weight(.medium)).foregroundStyle(WashiPalette.tokiCoral) }
                                                }
                                            }
                                            Spacer()
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture { appState.selectedAppID = app.id }
                                }
                            }.padding(6)
                        }
                        if !appState.batchSelectedApps.isEmpty {
                            HStack(spacing: 8) {
                                Text("已勾選 \(appState.batchSelectedApps.count) 套").font(.caption.weight(.bold))
                                Spacer()
                                GlowActionButton(title: "批次刪除 (\(ByteFormat.string(from: appState.batchSelectedAppsSize)))",
                                                 icon: "trash.fill", colors: colors, compact: true) { appState.requestBatchUninstallApps() }
                            }.padding(10).glassCard(cornerRadius: 13, padding: 4, highlight: WashiPalette.tokiCoral).padding(.top, 8)
                        }
                    }.frame(width: 304)

                    if let app = selectedApp { detailPane(app) }
                    else {
                        VStack(spacing: 12) {
                            Image(systemName: "app.dashed").font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("從左側選擇一個軟體以檢視與刪除").font(.headline).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).glassCard(cornerRadius: 18, padding: 20)
                    }
                }.padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 8)
            }
        }
    }

    private func detailPane(_ app: InstalledApp) -> some View {
        let ratio = Double(app.appSize) / Double(max(1, app.totalSize))
        return VStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack(spacing: 16) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path)).resizable().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(app.name).font(.title2.bold())
                            if let ver = app.version { TagPill(text: "v\(ver)", color: .secondary) }
                            if app.isRunning { TagPill(text: "執行中", color: WashiPalette.matchaSage) }
                        }
                        if let bid = app.bundleIdentifier { Text(bid).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if app.isRunning {
                        Button("先關閉軟體") { appState.quitRunningApp(bundleIdentifier: app.bundleIdentifier) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                VStack(spacing: 5) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)).frame(width: max(8, geo.size.width * ratio))
                            if app.relatedSize > 0 { Capsule().fill(WashiPalette.anzuAmber).frame(width: max(6, geo.size.width * (1 - ratio))) }
                        }
                    }.frame(height: 6)
                    HStack {
                        Label("本體 \(ByteFormat.string(from: app.appSize))", systemImage: "app.fill").font(.caption2).foregroundStyle(WashiPalette.tokiCoral)
                        Text("·").foregroundStyle(.tertiary)
                        Label("關聯殘留 \(ByteFormat.string(from: app.relatedSize))（\(app.relatedFiles.count) 項）", systemImage: "doc.on.doc").font(.caption2).foregroundStyle(WashiPalette.anzuAmber)
                        Spacer()
                        Text("總計 \(ByteFormat.string(from: app.totalSize))").font(.caption.weight(.bold).monospacedDigit())
                    }
                }
            }.padding(18)

            Divider().opacity(0.4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text("應用程式本體").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.top, 4)
                    GlassRowCard(isSelected: app.includeAppBundle, accent: WashiPalette.tokiCoral, cornerRadius: 11) {
                        HStack(spacing: 10) {
                            CircleCheckToggle(isOn: Binding(get: { app.includeAppBundle }, set: { appState.setAppIncludeBundle(appID: app.id, include: $0) }), accent: WashiPalette.tokiCoral)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(app.name).app").font(.callout.weight(.semibold))
                                Text(app.appURL.path).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(ByteFormat.string(from: app.appSize)).font(.callout.weight(.semibold).monospacedDigit())
                            Button { appState.revealInFinder(app.appURL) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless)
                        }
                    }

                    Text("關聯殘留檔與背景啟動項目 (\(app.relatedFiles.count))").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.top, 8)
                    if app.relatedFiles.isEmpty {
                        Text("未在 ~/Library 或系統背景服務目錄找到額外殘留檔案。").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                    } else {
                        ForEach(app.relatedFiles) { file in
                            GlassRowCard(isSelected: file.isSelected, accent: WashiPalette.anzuAmber, cornerRadius: 11) {
                                HStack(spacing: 10) {
                                    CircleCheckToggle(isOn: Binding(get: { file.isSelected },
                                                                    set: { appState.setAppRelatedFileSelected(appID: app.id, fileID: file.id, isSelected: $0) }),
                                                      accent: WashiPalette.anzuAmber)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(file.url.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1)
                                            TagPill(text: file.kind, color: WashiPalette.anzuAmber)
                                        }
                                        Text(file.url.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(ByteFormat.string(from: file.size)).font(.caption.weight(.semibold).monospacedDigit())
                                    Button { appState.revealInFinder(file.url) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }.padding(16)
            }

            Divider().opacity(0.4)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已選取移除：\(ByteFormat.string(from: app.selectedSize))").font(.callout.bold().monospacedDigit())
                    Text("一律移至垃圾桶，系統權限軟體將自動呼叫 macOS 授權").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                GlowActionButton(title: "刪除軟體（移至垃圾桶）", icon: "trash.fill", colors: colors, isDisabled: app.selectedURLs.isEmpty) {
                    appState.requestUninstallApp(app)
                }
            }.padding(14)
        }.glassCard(cornerRadius: 18, padding: 0)
    }
}
