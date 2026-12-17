import AppKit
import PikaRacoCore
import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable {
    case light = "和紙淺色", dark = "墨藍深色", system = "跟隨系統"
    var id: String { rawValue }
    var shortLabel: String { self == .light ? "和紙" : (self == .dark ? "墨藍" : "自動") }
    var icon: String { self == .light ? "sun.max" : (self == .dark ? "moon" : "circle.lefthalf.filled") }
}

enum WashiPalette {
    static let aiIndigo = Color(red: 0.27, green: 0.42, blue: 0.56), aiIndigoSoft = Color(red: 0.42, green: 0.56, blue: 0.69)
    static let asagiTeal = Color(red: 0.30, green: 0.54, blue: 0.60), asagiSoft = Color(red: 0.48, green: 0.68, blue: 0.72)
    static let fujiViolet = Color(red: 0.46, green: 0.43, blue: 0.62), fujiSoft = Color(red: 0.60, green: 0.56, blue: 0.75)
    static let matchaSage = Color(red: 0.33, green: 0.54, blue: 0.44), matchaSoft = Color(red: 0.49, green: 0.68, blue: 0.58)
    static let tokiCoral = Color(red: 0.78, green: 0.42, blue: 0.43), tokiSoft = Color(red: 0.87, green: 0.58, blue: 0.56)
    static let anzuAmber = Color(red: 0.79, green: 0.55, blue: 0.31), anzuSoft = Color(red: 0.88, green: 0.69, blue: 0.47)
    static let canvas = dyn((0.965, 0.957, 0.937, 1), (0.105, 0.114, 0.132, 1)), sidebar = dyn((0.945, 0.935, 0.910, 1), (0.088, 0.096, 0.114, 1))
    static let card = dyn((0.996, 0.994, 0.986, 1), (0.145, 0.156, 0.180, 1)), cardHover = dyn((1, 1, 1, 1), (1, 1, 1, 0.075))
    static let border = dyn((0.86, 0.84, 0.79, 0.88), (1, 1, 1, 0.09))
    private static func dyn(_ l: (CGFloat, CGFloat, CGFloat, CGFloat), _ d: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { let c = $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l; return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3) })
    }
}

extension SidebarSection {
    var gradientColors: [Color] {
        switch self {
        case .dashboard: [WashiPalette.aiIndigo, WashiPalette.asagiTeal]; case .systemJunk: [WashiPalette.asagiTeal, WashiPalette.aiIndigoSoft]
        case .developerJunk: [WashiPalette.fujiViolet, WashiPalette.aiIndigo]; case .loginItems: [WashiPalette.matchaSage, WashiPalette.asagiTeal]
        case .uninstaller: [WashiPalette.tokiCoral, WashiPalette.anzuAmber]; case .defaultApps: [WashiPalette.aiIndigo, WashiPalette.fujiViolet]
        case .spaceLens: [WashiPalette.anzuAmber, WashiPalette.tokiSoft]; case .duplicates: [WashiPalette.fujiViolet, WashiPalette.tokiSoft]
        case .systemMonitor: [WashiPalette.matchaSage, WashiPalette.matchaSoft]
        }
    }
    var primaryTone: Color { gradientColors[0] }
    var linearGradient: LinearGradient { LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

@MainActor enum PikaRacoBrandAssets {
    static let mascotImage: NSImage? = [Bundle.main.url(forResource: "AppIcon-source", withExtension: "png")?.path, FileManager.default.currentDirectoryPath + "/Resources/AppIcon-source.png"].compactMap { $0 }.lazy.compactMap(NSImage.init(contentsOfFile:)).first ?? appIconImage
    static let appIconImage: NSImage? = [Bundle.main.url(forResource: "AppIcon", withExtension: "png"), Bundle.main.url(forResource: "AppIcon", withExtension: "icns")].compactMap { $0 }.lazy.compactMap(NSImage.init(contentsOf:)).first ?? NSImage(contentsOfFile: FileManager.default.currentDirectoryPath + "/Resources/AppIcon.png") ?? NSApp?.applicationIconImage
    static let menuBarTemplateImage: NSImage? = {
        guard let cg = mascotImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let px = 36; var rgba = [UInt8](repeating: 0, count: px * px * 4)
        guard let ctx = CGContext(data: &rgba, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: px, height: px)); ctx.interpolationQuality = .high
        let sz = CGFloat(px) * 1.18, off = (CGFloat(px) - sz) / 2; ctx.draw(cg, in: CGRect(x: off, y: off, width: sz, height: sz))
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let lum = (0.299 * Double(rgba[i]) + 0.587 * Double(rgba[i + 1]) + 0.114 * Double(rgba[i + 2])) / 255
            rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0; rgba[i + 3] = UInt8((min(1, max(0, (0.90 - lum) / 0.35)) * 255).rounded())
        }
        guard let out = ctx.makeImage() else { return nil }
        let img = NSImage(cgImage: out, size: NSSize(width: 18, height: 18)); img.isTemplate = true; return img
    }()
}

struct PikaRacoBrandBadge: View {
    var size: CGFloat = 40, cornerRadius: CGFloat = 11
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.white)
            if let img = PikaRacoBrandAssets.mascotImage { Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill).scaleEffect(1.12).frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)) }
            else { GradientIconBadge(icon: "sparkles", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], size: size, cornerRadius: cornerRadius) }
        }.frame(width: size, height: size).overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(WashiPalette.border, lineWidth: 0.9)).shadow(color: .black.opacity(0.10), radius: 5, y: 2)
    }
}

struct AuroraBackground: View {
    let accentColors: [Color]
    var body: some View {
        ZStack {
            WashiPalette.canvas
            RadialGradient(colors: [(accentColors.first ?? WashiPalette.aiIndigo).opacity(0.09), .clear], center: .topTrailing, startRadius: 30, endRadius: 560)
            RadialGradient(colors: [(accentColors.last ?? WashiPalette.matchaSage).opacity(0.06), .clear], center: .bottomLeading, startRadius: 20, endRadius: 480)
        }.ignoresSafeArea()
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 18, padding: CGFloat = 20, highlight: Color? = nil) -> some View {
        self.padding(padding).background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(WashiPalette.card))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(highlight?.opacity(0.38) ?? WashiPalette.border, lineWidth: 1)).shadow(color: .black.opacity(0.06), radius: 11, y: 4)
    }
}

struct GlassRowCard<Content: View>: View {
    var isSelected = false, accent = WashiPalette.aiIndigo, cornerRadius: CGFloat = 15; @ViewBuilder let content: () -> Content; @State private var isHovered = false
    var body: some View {
        content().padding(.horizontal, 18).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(isSelected ? accent.opacity(0.09) : (isHovered ? WashiPalette.cardHover : WashiPalette.card)))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(isSelected ? accent.opacity(0.45) : WashiPalette.border, lineWidth: isSelected ? 1.2 : 0.9))
            .shadow(color: .black.opacity(isHovered ? 0.06 : 0.03), radius: isHovered ? 8 : 4, y: 2).animation(.easeOut(duration: 0.15), value: isHovered).animation(.easeOut(duration: 0.15), value: isSelected).onHover { isHovered = $0 }
    }
}

struct GlowActionButton: View {
    let title, icon: String; var colors = [WashiPalette.aiIndigo, WashiPalette.asagiTeal], isLoading = false, isDisabled = false, compact = false; let action: () -> Void; @State private var isHovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading { ProgressView().controlSize(.small).tint(.white) } else { Image(systemName: icon).font(compact ? .caption.weight(.medium) : .callout.weight(.medium)) }
                Text(title).font(compact ? .caption.weight(.semibold) : .callout.weight(.semibold))
            }.foregroundStyle(.white).padding(.horizontal, compact ? 15 : 22).padding(.vertical, compact ? 8 : 11)
                .background(Capsule().fill(LinearGradient(colors: isDisabled ? [.gray.opacity(0.42), .gray.opacity(0.36)] : colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: isDisabled ? .clear : (colors.first ?? WashiPalette.aiIndigo).opacity(isHovered ? 0.32 : 0.18), radius: isHovered ? 10 : 6, y: 3).opacity(isHovered && !isDisabled ? 0.94 : 1)
        }.buttonStyle(.plain).disabled(isDisabled || isLoading).onHover { isHovered = $0 }
    }
}

struct CircleCheckToggle: View {
    @Binding var isOn: Bool; var accent = WashiPalette.aiIndigo
    var body: some View {
        Button { withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) { isOn.toggle() } } label: {
            ZStack { Circle().fill(isOn ? accent : .clear).frame(width: 20, height: 20); Circle().strokeBorder(isOn ? accent : Color.secondary.opacity(0.38), lineWidth: 1.5).frame(width: 20, height: 20); if isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }.contentShape(Circle())
        }.buttonStyle(.plain)
    }
}

struct GradientIconBadge: View {
    let icon: String; let colors: [Color]; var size: CGFloat = 42, cornerRadius: CGFloat = 12
    var body: some View { ZStack { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)); Image(systemName: icon).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(.white) }.frame(width: size, height: size).shadow(color: (colors.first ?? WashiPalette.aiIndigo).opacity(0.20), radius: 5, y: 2) }
}

struct SoftIconBox: View {
    let icon: String; let color: Color; var size: CGFloat = 36, cornerRadius: CGFloat = 9
    var body: some View { ZStack { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(color.opacity(0.14)); Image(systemName: icon).font(.system(size: size * 0.41, weight: .medium)).foregroundStyle(color) }.frame(width: size, height: size) }
}

struct ModuleHeaderBar<Trailing: View>: View {
    let title, subtitle, icon: String; let colors: [Color]; @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 16) {
            GradientIconBadge(icon: icon, colors: colors, size: 46, cornerRadius: 13)
            VStack(alignment: .leading, spacing: 5) { Text(title).font(.system(size: 22, weight: .bold, design: .rounded)); Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            Spacer(minLength: 16); HStack(spacing: 10) { trailing() }
        }.padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 18)
    }
}

struct SearchPillField: View {
    let placeholder: String; @Binding var text: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary); TextField(placeholder, text: $text).textFieldStyle(.plain).font(.callout)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary) }.buttonStyle(.plain) }
        }.padding(.horizontal, 13).padding(.vertical, 8).background(Capsule().fill(WashiPalette.card)).overlay(Capsule().strokeBorder(WashiPalette.border, lineWidth: 1))
    }
}

struct FilterChipPill: View {
    let title: String; let isSelected: Bool; var color = WashiPalette.aiIndigo; let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 7).background(Capsule().fill(isSelected ? color : WashiPalette.card)).foregroundStyle(isSelected ? .white : .primary).overlay(Capsule().strokeBorder(isSelected ? .clear : WashiPalette.border, lineWidth: 0.9)) }.buttonStyle(.plain)
    }
}

struct FloatingActionDock<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { HStack(spacing: 14) { content() }.padding(.horizontal, 22).padding(.vertical, 14).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(WashiPalette.card.opacity(0.96))).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(WashiPalette.border, lineWidth: 1)).shadow(color: .black.opacity(0.10), radius: 16, y: 6).padding(.horizontal, 28).padding(.bottom, 22).padding(.top, 10) }
}

struct ScanningOrbView: View {
    let title, subtitle, icon: String; let colors: [Color]; @State private var rot = false; @State private var pulse = false
    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().fill(RadialGradient(colors: [(colors.first ?? WashiPalette.aiIndigo).opacity(0.16), .clear], center: .center, startRadius: 10, endRadius: 96)).frame(width: 192, height: 192).scaleEffect(pulse ? 1.08 : 0.94)
                Circle().strokeBorder((colors.first ?? WashiPalette.aiIndigo).opacity(0.18), lineWidth: 1.2).frame(width: 136, height: 136)
                Circle().trim(from: 0, to: 0.62).stroke(AngularGradient(colors: colors + [.clear], center: .center), style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).frame(width: 110, height: 110).rotationEffect(.degrees(rot ? 360 : 0))
                Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 74, height: 74).shadow(color: (colors.first ?? WashiPalette.aiIndigo).opacity(0.28), radius: 12, y: 4)
                Image(systemName: icon).font(.system(size: 28, weight: .medium)).foregroundStyle(.white)
            }.onAppear { withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) { rot = true }; withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { pulse = true } }
            VStack(spacing: 8) { Text(title).font(.title3.bold()); Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

struct FeatureEmptyStateView: View {
    let icon, title, description, buttonTitle: String; let colors: [Color]; let action: () -> Void
    var body: some View {
        VStack(spacing: 22) {
            ZStack { Circle().fill(RadialGradient(colors: [(colors.first ?? WashiPalette.aiIndigo).opacity(0.16), .clear], center: .center, startRadius: 6, endRadius: 74)).frame(width: 148, height: 148); GradientIconBadge(icon: icon, colors: colors, size: 70, cornerRadius: 20) }
            VStack(spacing: 10) { Text(title).font(.title2.bold()); Text(description).font(.callout).foregroundStyle(.secondary).lineSpacing(4).multilineTextAlignment(.center).frame(maxWidth: 460) }
            GlowActionButton(title: buttonTitle, icon: "magnifyingglass", colors: colors, action: action).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

struct CapsuleBar: View {
    let ratio: Double; let color: Color; var height: CGFloat = 6
    var body: some View { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.14)); Capsule().fill(color.gradient).frame(width: max(4, g.size.width * min(1, max(0, ratio)))) } }.frame(height: height) }
}

struct SparklineChart: View {
    let samples: [Double]; var color = WashiPalette.matchaSage, showGrid = false
    var body: some View {
        GeometryReader { g in
            let pts = samples.count >= 2 ? samples : [0.0, 0.0], step = g.size.width / CGFloat(max(1, pts.count - 1))
            let pt: (Int, Double) -> CGPoint = { CGPoint(x: CGFloat($0) * step, y: g.size.height * (1 - CGFloat(min(100, max(0, $1)) / 100))) }
            ZStack {
                if showGrid { VStack { Spacer(); Divider().opacity(0.25); Spacer(); Divider().opacity(0.25); Spacer() } }
                Path { p in p.move(to: CGPoint(x: 0, y: g.size.height)); for (i, v) in pts.enumerated() { p.addLine(to: pt(i, v)) }; p.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); p.closeSubpath() }.fill(LinearGradient(colors: [color.opacity(0.26), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in for (i, v) in pts.enumerated() { if i == 0 { p.move(to: pt(i, v)) } else { p.addLine(to: pt(i, v)) } } }.stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

struct TagPill: View {
    let text: String; var color = WashiPalette.aiIndigo, monospaced = false, dot = false
    var body: some View { HStack(spacing: 5) { if dot { Circle().fill(color).frame(width: 5.5, height: 5.5) }; Text(text).font(monospaced ? .caption2.monospaced() : .caption2.weight(.semibold)) }.padding(.horizontal, dot ? 9 : 8).padding(.vertical, dot ? 3.5 : 2.5).background(color.opacity(0.14)).foregroundStyle(color).clipShape(Capsule()) }
}

struct RingGaugeView: View {
    let progress: Double; let title, valueText: String; var subtitle = "", color = WashiPalette.aiIndigo, secondaryColor: Color? = nil, size: CGFloat = 110, lineWidth: CGFloat = 10
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.14), lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(1, max(0, progress))).stroke(AngularGradient(gradient: Gradient(colors: [secondaryColor ?? color.opacity(0.65), color]), center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(0.08, progress))), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)).rotationEffect(.degrees(-90)).shadow(color: color.opacity(0.35), radius: 5).animation(.spring(response: 0.55, dampingFraction: 0.8), value: progress)
            VStack(spacing: 2) {
                Text(valueText).font(.system(size: size * 0.20, weight: .bold, design: .rounded)).monospacedDigit()
                Text(title).font(.system(size: max(10, size * 0.105), weight: .semibold)).foregroundStyle(.secondary)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: max(9, size * 0.092))).foregroundStyle(.tertiary) }
            }.multilineTextAlignment(.center)
        }.frame(width: size, height: size)
    }
}

struct SafetyBadge: View { let level: CleanSafetyLevel; var body: some View { TagPill(text: level.rawValue, color: level == .safe ? WashiPalette.matchaSage : (level == .moderate ? WashiPalette.anzuAmber : WashiPalette.tokiCoral), dot: true) } }
struct RevealButton: View { @Environment(AppState.self) private var appState; let url: URL; var body: some View { Button { appState.revealInFinder(url) } label: { Image(systemName: "folder").foregroundStyle(.secondary) }.buttonStyle(.borderless).help("在 Finder 中顯示") } }
