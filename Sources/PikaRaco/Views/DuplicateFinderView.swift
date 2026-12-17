import PikaRacoCore
import SwiftUI

struct DuplicateFinderView: View {
    @Environment(AppState.self) private var appState
    private let colors = SidebarSection.duplicates.gradientColors

    var body: some View {
        @Bindable var state = appState
        VStack(spacing: 0) {
            ModuleHeaderBar(
                title: "重複檔案掃描與清理",
                subtitle: "三階段多核心引擎：檔案大小分組（排除硬連結）→ 快速特徵 → 完整串流 SHA-256 驗證",
                icon: SidebarSection.duplicates.sfSymbol, colors: colors
            ) {
                Picker("最小", selection: $state.duplicateMinSizeKB) {
                    Text("100 KB+").tag(100); Text("1 MB+").tag(1024); Text("10 MB+").tag(10 * 1024); Text("50 MB+").tag(50 * 1024)
                }.frame(width: 130)
                GlowActionButton(title: appState.isScanningDuplicates ? "比對中" : "開始掃描", icon: "magnifyingglass",
                                 colors: colors, isLoading: appState.isScanningDuplicates,
                                 isDisabled: appState.duplicateTargetFolders.isEmpty, compact: true) {
                    Task { await appState.scanDuplicates() }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("掃描範圍：").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(appState.duplicateTargetFolders, id: \.self) { folder in
                        HStack(spacing: 5) {
                            Image(systemName: "folder.fill").font(.caption2).foregroundStyle(WashiPalette.fujiViolet)
                            Text(folder.lastPathComponent).font(.caption.weight(.medium))
                            Button { appState.duplicateTargetFolders.removeAll { $0 == folder } } label: {
                                Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(WashiPalette.fujiViolet.opacity(0.14)).clipShape(Capsule())
                    }
                    Button {
                        if let u = appState.pickFolder(title: "加入重複檔案掃描資料夾"), !appState.duplicateTargetFolders.contains(u) {
                            appState.duplicateTargetFolders.append(u)
                        }
                    } label: { Label("加入資料夾", systemImage: "plus").font(.caption.weight(.semibold)) }
                        .buttonStyle(.bordered).controlSize(.small)
                }.padding(.horizontal, 28).padding(.bottom, 16)
            }

            if appState.isScanningDuplicates {
                ScanningOrbView(title: appState.duplicateProgress?.stage ?? "正在比對重複檔案...",
                                subtitle: appState.duplicateProgress.map { "已掃描 \($0.processedFiles) 個檔案 · 候選 \($0.candidateGroups) 項" } ?? "平行計算 SHA-256",
                                icon: SidebarSection.duplicates.sfSymbol, colors: colors)
            } else if !appState.hasScannedDuplicates {
                FeatureEmptyStateView(icon: SidebarSection.duplicates.sfSymbol, title: "精準找出完全相同的重複檔案",
                                      description: "預設保留每組最新一份並勾選舊副本；自動排除 APFS 硬連結並內建防呆保護確保至少保留一份。",
                                      buttonTitle: "開始掃描重複檔案", colors: colors) { Task { await appState.scanDuplicates() } }
            } else if appState.duplicateGroups.isEmpty {
                FeatureEmptyStateView(icon: "checkmark.seal.fill", title: "未發現內容完全相同的重複檔案", description: "所選資料夾中沒有重複副本！",
                                      buttonTitle: "重新掃描", colors: [WashiPalette.matchaSage, WashiPalette.matchaSoft]) { Task { await appState.scanDuplicates() } }
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(appState.duplicateGroups) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: "doc.on.doc.fill").foregroundStyle(WashiPalette.fujiViolet)
                                    Text("\(group.files.count) 份完全相同檔案 · 單檔 \(ByteFormat.string(from: group.fileSize))").font(.callout.bold())
                                    Spacer()
                                    TagPill(text: "SHA-256: \(group.sha256.prefix(12))…", color: .secondary, monospaced: true)
                                }
                                VStack(spacing: 8) {
                                    ForEach(group.files) { entry in
                                        GlassRowCard(isSelected: entry.isSelectedForTrash, accent: WashiPalette.fujiViolet, cornerRadius: 10) {
                                            HStack(spacing: 10) {
                                                CircleCheckToggle(isOn: Binding(get: { entry.isSelectedForTrash },
                                                                                set: { appState.setDuplicateFileSelected(groupID: group.id, fileID: entry.id, isSelected: $0) }),
                                                                  accent: WashiPalette.fujiViolet)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        Text(entry.url.lastPathComponent).font(.callout.weight(.semibold)).lineLimit(1)
                                                        TagPill(text: entry.isSelectedForTrash ? "移至垃圾桶" : "保留原檔",
                                                                color: entry.isSelectedForTrash ? WashiPalette.fujiViolet : WashiPalette.matchaSage)
                                                    }
                                                    Text(entry.url.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                                }
                                                Spacer()
                                                Text(entry.modifiedDate.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                                                Button { appState.revealInFinder(entry.url) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless)
                                            }
                                        }
                                    }
                                }
                            }.glassCard(cornerRadius: 15, padding: 14)
                        }
                    }.padding(.horizontal, 28).padding(.vertical, 10)
                }

                FloatingActionDock {
                    Button("智慧保留最新") { for i in appState.duplicateGroups.indices { appState.duplicateGroups[i].applySmartSelection(keepNewest: true) } }
                        .buttonStyle(.bordered).controlSize(.small)
                    Button("智慧保留最舊") { for i in appState.duplicateGroups.indices { appState.duplicateGroups[i].applySmartSelection(keepNewest: false) } }
                        .buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("預計安全釋放").font(.caption2).foregroundStyle(.secondary)
                        Text(ByteFormat.string(from: appState.duplicateSelectedSize)).font(.title3.bold().monospacedDigit())
                    }
                    GlowActionButton(title: "預覽並移至垃圾桶", icon: "trash.fill", colors: colors, isDisabled: appState.duplicateSelectedSize == 0) {
                        appState.requestCleanDuplicates()
                    }
                }
            }
        }
    }
}
