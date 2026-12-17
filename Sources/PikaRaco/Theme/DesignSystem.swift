import AppKit
import PikaRacoCore
import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable {
    case light = "和紙淺色", dark = "墨藍深色", system = "跟隨系統"
    var id: String { rawValue }
    var colorScheme: ColorScheme? { self == .system ? nil : (self == .dark ? .dark : .light) }
    var icon: String { self == .light ? "sun.max" : (self == .dark ? "moon" : "circle.lefthalf.filled") }
}

enum WashiPalette {
    static let aiIndigo = Color(red: 0.27, green: 0.42, blue: 0.56)
    static let aiIndigoSoft = Color(red: 0.42, green: 0.56, blue: 0.69)
    static let asagiTeal = Color(red: 0.30, green: 0.54, blue: 0.60)
    static let asagiSoft = Color(red: 0.48, green: 0.68, blue: 0.72)
    static let fujiViolet = Color(red: 0.46, green: 0.43, blue: 0.62)
    static let fujiSoft = Color(red: 0.60, green: 0.56, blue: 0.75)
    static let matchaSage = Color(red: 0.33, green: 0.54, blue: 0.44)
    static let matchaSoft = Color(red: 0.49, green: 0.68, blue: 0.58)
    static let tokiCoral = Color(red: 0.78, green: 0.42, blue: 0.43)
    static let tokiSoft = Color(red: 0.87, green: 0.58, blue: 0.56)
    static let anzuAmber = Color(red: 0.79, green: 0.55, blue: 0.31)
    static let anzuSoft = Color(red: 0.88, green: 0.69, blue: 0.47)

    static let washiCanvasLight = Color(red: 0.965, green: 0.957, blue: 0.937)
    static let washiSidebarLight = Color(red: 0.945, green: 0.935, blue: 0.910)
    static let washiCardLight = Color(red: 0.996, green: 0.994, blue: 0.986)
    static let washiBorderLight = Color(red: 0.86, green: 0.84, blue: 0.79)
    static let sumiCanvasDark = Color(red: 0.105, green: 0.114, blue: 0.132)
    static let sumiSidebarDark = Color(red: 0.088, green: 0.096, blue: 0.114)
    static let sumiCardDark = Color(red: 0.145, green: 0.156, blue: 0.180)
    static let sumiBorderDark = Color.white.opacity(0.09)
}

extension SidebarSection {
    var gradientColors: [Color] {
        switch self {
        case .dashboard: [WashiPalette.aiIndigo, WashiPalette.asagiTeal]
        case .systemJunk: [WashiPalette.asagiTeal, WashiPalette.aiIndigoSoft]
        case .developerJunk: [WashiPalette.fujiViolet, WashiPalette.aiIndigo]
        case .loginItems: [WashiPalette.matchaSage, WashiPalette.asagiTeal]
        case .uninstaller: [WashiPalette.tokiCoral, WashiPalette.anzuAmber]
        case .defaultApps: [WashiPalette.aiIndigo, WashiPalette.fujiViolet]
        case .spaceLens: [WashiPalette.anzuAmber, WashiPalette.tokiSoft]
        case .duplicates: [WashiPalette.fujiViolet, WashiPalette.tokiSoft]
        case .systemMonitor: [WashiPalette.matchaSage, WashiPalette.matchaSoft]
        }
    }
    var primaryTone: Color { gradientColors[0] }
    var linearGradient: LinearGradient { LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

// MARK: - Brand Artwork (Preserves PikaRaco Mascot & Menu Bar Template Icon)

@MainActor
enum PikaRacoBrandAssets {
    static let mascotImage: NSImage? = {
        for path in [Bundle.main.url(forResource: "AppIcon-source", withExtension: "png")?.path,
                     FileManager.default.currentDirectoryPath + "/Resources/AppIcon-source.png"].compactMap({ $0 }) {
            if let img = NSImage(contentsOfFile: path) { return img }
        }
        return appIconImage
    }()

    static let appIconImage: NSImage? = {
        for url in [Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
                    Bundle.main.url(forResource: "AppIcon", withExtension: "icns")].compactMap({ $0 }) {
            if let img = NSImage(contentsOf: url) { return img }
        }
        return NSImage(contentsOfFile: FileManager.default.currentDirectoryPath + "/Resources/AppIcon.png") ?? NSApp?.applicationIconImage
    }()

    static let menuBarTemplateImage: NSImage? = {
        guard let cg = mascotImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let px = 36
        var rgba = [UInt8](repeating: 0, count: px * px * 4)
        guard let ctx = CGContext(data: &rgba, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: px, height: px))
        ctx.interpolationQuality = .high
        let drawSize = CGFloat(px) * 1.18, offset = (CGFloat(px) - drawSize) / 2
        ctx.draw(cg, in: CGRect(x: offset, y: offset, width: drawSize, height: drawSize))
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let lum = 0.299 * Double(rgba[i]) / 255 + 0.587 * Double(rgba[i + 1]) / 255 + 0.114 * Double(rgba[i + 2]) / 255
            rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0
            rgba[i + 3] = UInt8((min(1, max(0, (0.90 - lum) / 0.35)) * 255).rounded())
        }
        guard let outCG = ctx.makeImage() else { return nil }
        let img = NSImage(cgImage: outCG, size: NSSize(width: 18, height: 18))
        img.isTemplate = true
        return img
    }()
}

struct PikaRacoBrandBadge: View {
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 11
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.white)
            if let img = PikaRacoBrandAssets.mascotImage {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .scaleEffect(1.12).frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                GradientIconBadge(icon: "sparkles", colors: [WashiPalette.aiIndigo, WashiPalette.asagiTeal], size: size, cornerRadius: cornerRadius)
            }
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.16) : WashiPalette.washiBorderLight, lineWidth: 0.9))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.26 : 0.08), radius: 5, y: 2)
    }
}

// MARK: - Surfaces, Cards & Controls

struct AuroraBackground: View {
    let accentColors: [Color]
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        ZStack {
            colorScheme == .dark ? WashiPalette.sumiCanvasDark : WashiPalette.washiCanvasLight
            RadialGradient(colors: [(accentColors.first ?? WashiPalette.aiIndigo).opacity(colorScheme == .dark ? 0.11 : 0.075), .clear],
                           center: .topTrailing, startRadius: 30, endRadius: 560)
            RadialGradient(colors: [(accentColors.last ?? WashiPalette.matchaSage).opacity(colorScheme == .dark ? 0.07 : 0.05), .clear],
                           center: .bottomLeading, startRadius: 20, endRadius: 480)
        }.ignoresSafeArea()
    }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18; var padding: CGFloat = 20; var highlightColor: Color?
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content.padding(padding)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(highlightColor?.opacity(colorScheme == .dark ? 0.42 : 0.36)
                              ?? (colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight.opacity(0.85)), lineWidth: 1))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.045), radius: colorScheme == .dark ? 10 : 12, y: 4)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 18, padding: CGFloat = 20, highlight: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, padding: padding, highlightColor: highlight))
    }
}

struct GlassRowCard<Content: View>: View {
    var isSelected = false; var accent = WashiPalette.aiIndigo; var cornerRadius: CGFloat = 15
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let fill: Color = isSelected ? accent.opacity(colorScheme == .dark ? 0.14 : 0.065)
            : (isHovered ? (colorScheme == .dark ? Color.white.opacity(0.075) : .white)
               : (colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight))
        let stroke: Color = isSelected ? accent.opacity(0.45)
            : (isHovered ? (colorScheme == .dark ? Color.white.opacity(0.16) : WashiPalette.washiBorderLight)
               : (colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight.opacity(0.75)))
        content().padding(.horizontal, 18).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(stroke, lineWidth: isSelected ? 1.2 : 0.9))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.12 : (isHovered ? 0.05 : 0.025)), radius: isHovered ? 8 : 4, y: 2)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: isSelected)
            .onHover { isHovered = $0 }
    }
}

struct GlowActionButton: View {
    let title: String; let icon: String
    var colors = [WashiPalette.aiIndigo, WashiPalette.asagiTeal]
    var isLoading = false; var isDisabled = false; var compact = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading { ProgressView().controlSize(.small).tint(.white) }
                else { Image(systemName: icon).font(compact ? .caption.weight(.medium) : .callout.weight(.medium)) }
                Text(title).font(compact ? .caption.weight(.semibold) : .callout.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 15 : 22).padding(.vertical, compact ? 8 : 11)
            .background(Capsule().fill(LinearGradient(colors: isDisabled ? [.gray.opacity(0.42), .gray.opacity(0.36)] : colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
            .shadow(color: isDisabled ? .clear : (colors.first ?? WashiPalette.aiIndigo).opacity(isHovered ? 0.32 : 0.18), radius: isHovered ? 10 : 6, y: 3)
            .opacity(isHovered && !isDisabled ? 0.94 : 1)
        }
        .buttonStyle(.plain).disabled(isDisabled || isLoading).onHover { isHovered = $0 }
    }
}

struct CircleCheckToggle: View {
    @Binding var isOn: Bool; var accent = WashiPalette.aiIndigo
    var body: some View {
        Button { withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) { isOn.toggle() } } label: {
            ZStack {
                Circle().fill(isOn ? accent : .clear).frame(width: 20, height: 20)
                Circle().strokeBorder(isOn ? accent : Color.secondary.opacity(0.38), lineWidth: 1.5).frame(width: 20, height: 20)
                if isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
            }.contentShape(Circle())
        }.buttonStyle(.plain)
    }
}

struct GradientIconBadge: View {
    let icon: String; let colors: [Color]; var size: CGFloat = 42; var cornerRadius: CGFloat = 12
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: icon).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(.white)
        }.frame(width: size, height: size).shadow(color: (colors.first ?? WashiPalette.aiIndigo).opacity(0.20), radius: 5, y: 2)
    }
}

struct ModuleHeaderBar<Trailing: View>: View {
    let title: String; let subtitle: String; let icon: String; let colors: [Color]
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 16) {
            GradientIconBadge(icon: icon, colors: colors, size: 46, cornerRadius: 13)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 16)
            HStack(spacing: 10) { trailing() }
        }.padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 18)
    }
}

struct SearchPillField: View {
    let placeholder: String; @Binding var text: String
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(.callout)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(Capsule().fill(colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight))
        .overlay(Capsule().strokeBorder(colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight, lineWidth: 1))
    }
}

struct FilterChipPill: View {
    let title: String; let isSelected: Bool; var color = WashiPalette.aiIndigo; let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(isSelected ? color : (colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight)))
                .foregroundStyle(isSelected ? .white : .primary)
                .overlay(Capsule().strokeBorder(isSelected ? .clear : (colorScheme == .dark ? WashiPalette.sumiBorderDark : WashiPalette.washiBorderLight), lineWidth: 0.9))
        }.buttonStyle(.plain)
    }
}

struct FloatingActionDock<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 14) { content() }
            .padding(.horizontal, 22).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill((colorScheme == .dark ? WashiPalette.sumiCardDark : WashiPalette.washiCardLight).opacity(0.96)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(colorScheme == .dark ? Color.white.opacity(0.12) : WashiPalette.washiBorderLight, lineWidth: 1))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 16, y: 6)
            .padding(.horizontal, 28).padding(.bottom, 22).padding(.top, 10)
    }
}

struct ScanningOrbView: View {
    let title: String; let subtitle: String; let icon: String; let colors: [Color]
    @State private var rot = false; @State private var pulse = false
    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().fill(RadialGradient(colors: [(colors.first ?? WashiPalette.aiIndigo).opacity(0.16), .clear], center: .center, startRadius: 10, endRadius: 96))
                    .frame(width: 192, height: 192).scaleEffect(pulse ? 1.08 : 0.94)
                Circle().strokeBorder((colors.first ?? WashiPalette.aiIndigo).opacity(0.18), lineWidth: 1.2).frame(width: 136, height: 136)
                Circle().trim(from: 0, to: 0.62).stroke(AngularGradient(colors: colors + [.clear], center: .center), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .frame(width: 110, height: 110).rotationEffect(.degrees(rot ? 360 : 0))
                Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 74, height: 74)
                    .shadow(color: (colors.first ?? WashiPalette.aiIndigo).opacity(0.28), radius: 12, y: 4)
                Image(systemName: icon).font(.system(size: 28, weight: .medium)).foregroundStyle(.white)
            }
            .onAppear {
                withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) { rot = true }
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { pulse = true }
            }
            VStack(spacing: 8) {
                Text(title).font(.title3.bold())
                Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

struct FeatureEmptyStateView: View {
    let icon: String; let title: String; let description: String; let buttonTitle: String; let colors: [Color]; let action: () -> Void
    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle().fill(RadialGradient(colors: [(colors.first ?? WashiPalette.aiIndigo).opacity(0.16), .clear], center: .center, startRadius: 6, endRadius: 74)).frame(width: 148, height: 148)
                GradientIconBadge(icon: icon, colors: colors, size: 70, cornerRadius: 20)
            }
            VStack(spacing: 10) {
                Text(title).font(.title2.bold())
                Text(description).font(.callout).foregroundStyle(.secondary).lineSpacing(4).multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            GlowActionButton(title: buttonTitle, icon: "magnifyingglass", colors: colors, action: action).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

// MARK: - Shared Reusable Micro-Widgets (Eliminates Chart/Bar Duplication Across Views)

struct CapsuleBar: View {
    let ratio: Double; let color: Color; var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.14))
                Capsule().fill(color.gradient).frame(width: max(4, geo.size.width * min(1, max(0, ratio))))
            }
        }.frame(height: height)
    }
}

struct SparklineChart: View {
    let samples: [Double]; var color = WashiPalette.matchaSage; var showGrid = false
    var body: some View {
        GeometryReader { geo in
            let pts = samples.count >= 2 ? samples : [0.0, 0.0]
            let stepX = geo.size.width / CGFloat(max(1, pts.count - 1))
            ZStack {
                if showGrid {
                    VStack { Spacer(); Divider().opacity(0.25); Spacer(); Divider().opacity(0.25); Spacer() }
                }
                Path { p in
                    p.move(to: CGPoint(x: 0, y: geo.size.height))
                    for (i, v) in pts.enumerated() { p.addLine(to: CGPoint(x: CGFloat(i) * stepX, y: geo.size.height * (1 - CGFloat(min(100, max(0, v)) / 100)))) }
                    p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height)); p.closeSubpath()
                }.fill(LinearGradient(colors: [color.opacity(0.26), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    for (i, v) in pts.enumerated() {
                        let pt = CGPoint(x: CGFloat(i) * stepX, y: geo.size.height * (1 - CGFloat(min(100, max(0, v)) / 100)))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }.stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

struct TagPill: View {
    let text: String; var color = WashiPalette.aiIndigo; var monospaced = false
    var body: some View {
        Text(text)
            .font(monospaced ? .caption2.monospaced() : .caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2.5)
            .background(color.opacity(0.14)).foregroundStyle(color).clipShape(Capsule())
    }
}
