import AppKit
import SwiftUI

@main
struct PikaRacoApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("PikaRaco", id: "main") {
            ContentView()
                .environment(appState)
                .frame(minWidth: 1020, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra {
            MenuBarView()
                .environment(appState)
        } label: {
            MenuBarLabelView(appState: appState)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabelView: View {
    let appState: AppState

    var body: some View {
        HStack(spacing: 4) {
            if let icon = PikaRacoBrandAssets.menuBarTemplateImage {
                Image(nsImage: icon)
            } else {
                Image(systemName: "sparkles")
            }
            if appState.highLoadWarning != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
            }
            Text("\(Int(appState.metrics.diskUsageRatio * 100))%")
                .monospacedDigit()
        }
    }
}
