import PikaRacoCore
import SwiftUI

struct RingGaugeView: View {
    let progress: Double; let title, valueText: String
    var subtitle = ""; var color = WashiPalette.aiIndigo; var secondaryColor: Color?
    var size: CGFloat = 110; var lineWidth: CGFloat = 10

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.14), lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(1, max(0, progress)))
                .stroke(AngularGradient(gradient: Gradient(colors: [secondaryColor ?? color.opacity(0.65), color]),
                                        center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(0.08, progress))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.35), radius: 5)
                .animation(.spring(response: 0.55, dampingFraction: 0.8), value: progress)
            VStack(spacing: 2) {
                Text(valueText).font(.system(size: size * 0.20, weight: .bold, design: .rounded)).monospacedDigit()
                Text(title).font(.system(size: max(10, size * 0.105), weight: .semibold)).foregroundStyle(.secondary)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: max(9, size * 0.092))).foregroundStyle(.tertiary) }
            }.multilineTextAlignment(.center)
        }.frame(width: size, height: size)
    }
}

struct SafetyBadge: View {
    let level: CleanSafetyLevel
    var color: Color { level == .safe ? WashiPalette.matchaSage : (level == .moderate ? WashiPalette.anzuAmber : WashiPalette.tokiCoral) }
    var body: some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 5.5, height: 5.5); Text(level.rawValue).font(.caption2.weight(.semibold)) }
            .padding(.horizontal, 9).padding(.vertical, 3.5).background(color.opacity(0.13)).foregroundStyle(color).clipShape(Capsule())
    }
}
