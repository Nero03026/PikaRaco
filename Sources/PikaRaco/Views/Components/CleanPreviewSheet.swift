import PikaRacoCore
import SwiftUI

struct CleanPreviewSheet: View {
    @Environment(AppState.self) private var appState
    let request: PendingCleanRequest

    var body: some View {
        ZStack {
            AuroraBackground(accentColors: [WashiPalette.aiIndigo, WashiPalette.matchaSage])
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    GradientIconBadge(icon: "trash", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], size: 46, cornerRadius: 13)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(request.title).font(.title3.bold())
                        Text("共 \(request.targets.count) 個項目 · 預計釋放 \(ByteFormat.string(from: request.totalSize))").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield.fill").foregroundStyle(WashiPalette.matchaSage).font(.title3)
                        Text("安全保證：所有項目只會**移至系統垃圾桶**，不會直接永久刪除，隨時可從垃圾桶還原。").font(.callout)
                        Spacer()
                    }
                    if !request.appsToQuitBeforeClean.isEmpty {
                        Text("• 偵測到 \(request.appsToQuitBeforeClean.count) 套執行中的軟體，確認後將先自動關閉再移至垃圾桶。").font(.caption).foregroundStyle(.secondary)
                    }
                    if request.mayRequireAdmin {
                        Text("• 部分位於 `/Applications` 或 `/Library/Launch*` 的項目可能需要輸入 macOS 密碼 / Touch ID 授權。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(14).background(WashiPalette.matchaSage.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(WashiPalette.matchaSage.opacity(0.28), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.horizontal, 24).padding(.bottom, 16)

                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(request.targets) { t in
                            GlassRowCard(cornerRadius: 12) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(t.name).font(.callout.weight(.semibold)).lineLimit(1)
                                            TagPill(text: t.categoryLabel, color: WashiPalette.aiIndigo)
                                        }
                                        Text(t.url.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(ByteFormat.string(from: t.size)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                    Button { appState.revealInFinder(t.url) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 6)
                }.frame(minHeight: 240, maxHeight: 360)

                HStack(spacing: 14) {
                    Button("取消") { appState.pendingCleanRequest = nil }.buttonStyle(.bordered).controlSize(.large).keyboardShortcut(.cancelAction).disabled(appState.isCleaning)
                    Spacer()
                    if appState.isCleaning { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在安全移至垃圾桶...").font(.callout).foregroundStyle(.secondary) } }
                    GlowActionButton(title: "確認移至垃圾桶 (\(ByteFormat.string(from: request.totalSize)))", icon: "trash.fill",
                                     colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], isLoading: appState.isCleaning) {
                        Task { await appState.executePendingClean() }
                    }.keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 24).padding(.vertical, 18)
            }
        }.frame(width: 680)
    }
}
