import PikaRacoCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @State private var orbPulse = false
    @State private var orbSpin = false

    private var totalDiscoverableBytes: Int64 { appState.systemJunkTotalReclaimable + appState.developerJunkTotalReclaimable }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                heroCard
                if !appState.hasFullDiskAccess { permissionBanner }
                HStack(spacing: 18) { cpuCard; memoryCard; trashCard }

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("整理與清理項目").font(.system(size: 18, weight: .bold, design: .rounded))
                        Spacer()
                        Text("所有項目皆先預覽、預設移至垃圾桶").font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 18)], spacing: 18) {
                        moduleTile(.systemJunk, "快取、瀏覽器暫存、應用程式日誌與當機報告", appState.hasScannedSystemJunk ? ByteFormat.string(from: appState.systemJunkTotalReclaimable) : "等待掃描")
                        moduleTile(.developerJunk, "Xcode DerivedData、Homebrew、npm / pnpm、pip、Cargo", appState.hasScannedDeveloperJunk ? ByteFormat.string(from: appState.developerJunkTotalReclaimable) : "等待掃描")
                        moduleTile(.loginItems, "白話辨識背景服務能不能移除，一鍵清除已刪除幽靈紀錄", appState.hasScannedBackgroundItems ? "\(appState.notInstalledBackgroundCount) 項可清理" : "分析背景")
                        moduleTile(.uninstaller, "單一或批次刪除軟體，同步清除殘留設定與背景啟動服務", appState.hasScannedApps ? "\(appState.installedApps.count) 套軟體" : "檢視軟體")
                        moduleTile(.defaultApps, "統一管理各種副檔名預設開啟軟體，支援整組一鍵套用", appState.hasScannedAssociations ? "\(appState.fileAssociations.count) 種格式" : "管理關聯")
                        moduleTile(.spaceLens, "視覺化資料夾空間比例分析與大檔案 / 久未存取篩選", appState.hasScannedLargeFiles ? "\(appState.largeFiles.count) 個大檔案" : "探索空間")
                        moduleTile(.duplicates, "三階段 SHA-256 精準找出重複檔案，智慧保留最新版本", appState.hasScannedDuplicates ? "\(appState.duplicateGroups.count) 組重複" : "掃描重複")
                    }
                }
            }.padding(.horizontal, 32).padding(.vertical, 30)
        }
    }

    private var heroCard: some View {
        HStack(spacing: 30) {
            ZStack {
                Circle().fill(RadialGradient(colors: [WashiPalette.aiIndigo.opacity(0.16), .clear], center: .center, startRadius: 15, endRadius: 82))
                    .frame(width: 156, height: 156).scaleEffect(orbPulse ? 1.06 : 0.95)
                Circle().trim(from: 0.05, to: 0.92)
                    .stroke(AngularGradient(colors: [WashiPalette.asagiSoft.opacity(0.25), WashiPalette.aiIndigo, WashiPalette.matchaSage], center: .center),
                            style: StrokeStyle(lineWidth: appState.isRunningSmartScan ? 3.5 : 2.2, lineCap: .round))
                    .frame(width: 120, height: 120).rotationEffect(.degrees(orbSpin ? 360 : 0))
                Button { Task { await appState.runSmartScan() } } label: {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 98, height: 98).shadow(color: WashiPalette.aiIndigo.opacity(0.26), radius: 12, y: 5)
                        VStack(spacing: 4) {
                            if appState.isRunningSmartScan {
                                ProgressView().tint(.white)
                                Text("整理檢查中").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                            } else {
                                Image(systemName: "sparkles").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
                                Text("智慧掃描").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            }
                        }
                    }
                }.buttonStyle(.plain).disabled(appState.isRunningSmartScan)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { orbPulse = true }
                withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) { orbSpin = true }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Mac 日常整理中心").font(.system(size: 24, weight: .bold, design: .rounded))
                    TagPill(text: "安全移至垃圾桶", color: WashiPalette.matchaSage)
                }
                Text("輕輕一點，全面檢視系統快取、開發者暫存、背景登入項目與已安裝軟體。保持恰到好處的留白與秩序，讓 Mac 隨時輕盈順暢。")
                    .font(.callout).foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    statPill("sparkles", "可清理快取", (appState.hasScannedSystemJunk || appState.hasScannedDeveloperJunk) ? ByteFormat.string(from: totalDiscoverableBytes) : "點擊左側掃描", WashiPalette.asagiTeal)
                    statPill("bolt.badge.clock", "背景可清理", appState.hasScannedBackgroundItems ? "\(appState.notInstalledBackgroundCount) 項" : "未掃描", WashiPalette.matchaSage)
                    if appState.totalSessionReclaimedBytes > 0 {
                        statPill("checkmark.seal", "本次已釋放", ByteFormat.string(from: appState.totalSessionReclaimedBytes), WashiPalette.aiIndigo)
                    }
                }.padding(.top, 4)
            }

            Spacer(minLength: 12)
            RingGaugeView(
                progress: appState.metrics.diskUsageRatio, title: "磁碟空間",
                valueText: "\(Int(appState.metrics.diskUsageRatio * 100))%",
                subtitle: "剩餘 \(ByteFormat.string(from: appState.metrics.availableDiskBytes))",
                color: appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.tokiCoral : WashiPalette.aiIndigo,
                secondaryColor: appState.metrics.diskUsageRatio > 0.85 ? WashiPalette.anzuAmber : WashiPalette.asagiSoft,
                size: 128, lineWidth: 10
            )
        }.glassCard(cornerRadius: 22, padding: 28)
    }

    private func statPill(_ icon: String, _ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.caption).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
                Text(value).font(.caption.weight(.bold).monospacedDigit())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(color.opacity(0.09)).overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.8)).clipShape(Capsule())
    }

    private var permissionBanner: some View {
        HStack(spacing: 16) {
            GradientIconBadge(icon: "lock.shield", colors: [WashiPalette.anzuAmber, WashiPalette.tokiCoral], size: 42, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 4) {
                Text("建議開啟「完全磁碟取用權限」").font(.callout.weight(.bold))
                Text("授權後可完整讀取垃圾桶大小、Safari / Mail 快取及受保護系統目錄。").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("重新檢查") { appState.refreshPermissions() }.buttonStyle(.bordered)
            GlowActionButton(title: "前往系統設定", icon: "gearshape", colors: [WashiPalette.anzuAmber, WashiPalette.tokiCoral], compact: true) {
                appState.openFullDiskAccessSettings()
            }
        }.glassCard(cornerRadius: 16, padding: 18, highlight: WashiPalette.anzuAmber)
    }

    private var cpuCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "cpu").foregroundStyle(WashiPalette.matchaSage)
                Text("CPU 負載").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f%%", appState.metrics.cpuUsagePercent)).font(.title3.bold().monospacedDigit())
            }
            SparklineChart(samples: appState.cpuHistory).frame(height: 40)
            Text(String(format: "使用者 %.1f%% · 系統 %.1f%%", appState.metrics.cpuUserPercent, appState.metrics.cpuSystemPercent))
                .font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 18, padding: 18)
    }

    private var memoryCard: some View {
        let total = max(1.0, Double(appState.metrics.totalMemoryBytes))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "memorychip").foregroundStyle(WashiPalette.fujiViolet)
                Text("實體記憶體").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(ByteFormat.string(from: Int64(appState.metrics.usedMemoryBytes))).font(.title3.bold().monospacedDigit())
            }
            GeometryReader { geo in
                HStack(spacing: 2.5) {
                    RoundedRectangle(cornerRadius: 3.5).fill(WashiPalette.fujiViolet).frame(width: max(2, geo.size.width * Double(appState.metrics.activeMemoryBytes) / total))
                    RoundedRectangle(cornerRadius: 3.5).fill(WashiPalette.anzuAmber).frame(width: max(2, geo.size.width * Double(appState.metrics.wiredMemoryBytes) / total))
                    RoundedRectangle(cornerRadius: 3.5).fill(WashiPalette.asagiTeal).frame(width: max(2, geo.size.width * Double(appState.metrics.compressedMemoryBytes) / total))
                    RoundedRectangle(cornerRadius: 3.5).fill(Color.secondary.opacity(0.15))
                }
            }.frame(height: 8).padding(.vertical, 16)
            HStack {
                Text("壓力：\(appState.metrics.memoryPressure.rawValue) · Swap \(ByteFormat.string(from: Int64(appState.metrics.swapUsedBytes)))")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(appState.metrics.memoryUsageRatio * 100))%").font(.caption2.weight(.semibold)).foregroundStyle(WashiPalette.fujiViolet)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 18, padding: 18)
    }

    private var trashCard: some View {
        Button { appState.openTrashInFinder() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "trash").foregroundStyle(WashiPalette.anzuAmber)
                    Text("系統垃圾桶").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "arrow.up.right.circle").foregroundStyle(.secondary)
                }
                Text(ByteFormat.string(from: appState.trashSizeBytes))
                    .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit()).padding(.vertical, 6)
                Text("點擊於 Finder 開啟檢視、還原或清空").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 18, padding: 18)
        }.buttonStyle(.plain)
    }

    private func moduleTile(_ section: SidebarSection, _ desc: String, _ stat: String) -> some View {
        DashboardModuleTile(section: section, description: desc, stat: stat) { appState.selectedSection = section }
    }
}

private struct DashboardModuleTile: View {
    let section: SidebarSection; let description: String; let stat: String; let action: () -> Void
    @State private var isHovered = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    GradientIconBadge(icon: section.sfSymbol, colors: section.gradientColors, size: 42, cornerRadius: 12)
                    Spacer()
                    TagPill(text: stat, color: section.primaryTone)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(section.rawValue).font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).offset(x: isHovered ? 3 : 0)
                    }
                    Text(description).font(.caption).foregroundStyle(.secondary).lineSpacing(3).multilineTextAlignment(.leading).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 18, padding: 20, highlight: isHovered ? section.primaryTone : nil)
                .animation(.easeOut(duration: 0.16), value: isHovered)
        }.buttonStyle(.plain).onHover { isHovered = $0 }
    }
}
