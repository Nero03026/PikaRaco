#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Usage: swift scripts/generate_dmg_bg.swift <mascotPath> <outRetinaPng> [version] [previewPng] [appBundlePath]
let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: generate_dmg_bg.swift <mascotPath> <outRetinaPng> [version] [previewPng] [appBundlePath]\n", stderr)
    exit(1)
}

let mascotPath = args[1]
let outRetinaPath = args[2]
let versionText = args.count >= 4 ? args[3] : "1.5.0"
let previewPath = args.count >= 5 ? args[4] : nil
let appBundlePath = args.count >= 6 ? args[5] : nil

let canvasW: CGFloat = 660
let canvasH: CGFloat = 440

// MARK: - Japanese Washi Palette (strict sRGB to prevent Finder profile shifts)

let washiTopLeft     = NSColor(srgbRed: 0.969, green: 0.961, blue: 0.941, alpha: 1.0) // #F7F5F0
let washiBottomRight = NSColor(srgbRed: 0.949, green: 0.937, blue: 0.906, alpha: 1.0) // #F2EFE7
let washiCardFill    = NSColor(srgbRed: 0.996, green: 0.994, blue: 0.986, alpha: 0.92) // #FEFDFA
let washiBorder      = NSColor(srgbRed: 0.855, green: 0.835, blue: 0.788, alpha: 0.90) // #DAD5C9
let aiIndigo         = NSColor(srgbRed: 0.27,  green: 0.42,  blue: 0.56,  alpha: 1.0)  // #456B8F
let asagiTeal        = NSColor(srgbRed: 0.30,  green: 0.54,  blue: 0.60,  alpha: 1.0)  // #4D8A99
let matchaSage       = NSColor(srgbRed: 0.33,  green: 0.54,  blue: 0.44,  alpha: 1.0)  // #548A70
let sumiPrimary      = NSColor(srgbRed: 0.145, green: 0.173, blue: 0.212, alpha: 1.0) // #252C36
let sumiSecondary    = NSColor(srgbRed: 0.388, green: 0.427, blue: 0.475, alpha: 1.0) // #636D79
let sumiTertiary     = NSColor(srgbRed: 0.545, green: 0.576, blue: 0.612, alpha: 1.0) // #8B939C

// Convert top-down coordinates (Finder origin) to bottom-up (AppKit origin)
func rectTopDown(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> NSRect {
    NSRect(x: x, y: canvasH - y - h, width: w, height: h)
}

func pointTopDown(x: CGFloat, y: CGFloat) -> NSPoint {
    NSPoint(x: x, y: canvasH - y)
}

func drawSparkle(centerTopDown: NSPoint, radius: CGFloat, color: NSColor) {
    let c = pointTopDown(x: centerTopDown.x, y: centerTopDown.y)
    let inner = radius * 0.24
    let path = NSBezierPath()
    path.move(to: NSPoint(x: c.x, y: c.y + radius))
    path.curve(
        to: NSPoint(x: c.x + radius, y: c.y),
        controlPoint1: NSPoint(x: c.x + inner * 0.3, y: c.y + inner),
        controlPoint2: NSPoint(x: c.x + inner, y: c.y + inner * 0.3)
    )
    path.curve(
        to: NSPoint(x: c.x, y: c.y - radius),
        controlPoint1: NSPoint(x: c.x + inner, y: c.y - inner * 0.3),
        controlPoint2: NSPoint(x: c.x + inner * 0.3, y: c.y - inner)
    )
    path.curve(
        to: NSPoint(x: c.x - radius, y: c.y),
        controlPoint1: NSPoint(x: c.x - inner * 0.3, y: c.y - inner),
        controlPoint2: NSPoint(x: c.x - inner, y: c.y - inner * 0.3)
    )
    path.curve(
        to: NSPoint(x: c.x, y: c.y + radius),
        controlPoint1: NSPoint(x: c.x - inner, y: c.y + inner * 0.3),
        controlPoint2: NSPoint(x: c.x - inner * 0.3, y: c.y + inner)
    )
    path.close()
    color.setFill()
    path.fill()
}

func drawBubble(centerTopDown: NSPoint, radius: CGFloat, tint: NSColor, alpha: CGFloat) {
    let r = rectTopDown(x: centerTopDown.x - radius, y: centerTopDown.y - radius, w: radius * 2, h: radius * 2)
    let oval = NSBezierPath(ovalIn: r)
    tint.withAlphaComponent(alpha * 0.35).setFill()
    oval.fill()
    tint.withAlphaComponent(alpha).setStroke()
    oval.lineWidth = 1.1
    oval.stroke()

    // Tiny specular highlight
    let hlR = radius * 0.25
    let hlRect = rectTopDown(
        x: centerTopDown.x - radius * 0.45 - hlR,
        y: centerTopDown.y - radius * 0.45 - hlR,
        w: hlR * 2,
        h: hlR * 2
    )
    NSColor.white.withAlphaComponent(alpha * 1.4).setFill()
    NSBezierPath(ovalIn: hlRect).fill()
}

func roundedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    if let desc = base.fontDescriptor.withDesign(.rounded),
       let rounded = NSFont(descriptor: desc, size: size) {
        return rounded
    }
    return base
}

func drawText(
    _ text: String,
    font: NSFont,
    color: NSColor,
    originTopDown: NSPoint,
    centeredX: Bool = false
) -> NSSize {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let attr = NSAttributedString(string: text, attributes: attrs)
    let size = attr.size()
    let x = centeredX ? originTopDown.x - size.width / 2.0 : originTopDown.x
    let rect = rectTopDown(x: x, y: originTopDown.y, w: ceil(size.width) + 2, h: ceil(size.height) + 2)
    attr.draw(in: rect)
    return size
}

func renderDMGBackground(scale: CGFloat, includePreviewIcons: Bool) -> CGImage {
    let pxW = Int(canvasW * scale)
    let pxH = Int(canvasH * scale)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    let cg = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    cg.interpolationQuality = .high
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.scaleBy(x: scale, y: scale)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.current = nsCtx

    // 1. Base Washi Paper Gradient
    let fullRect = NSRect(x: 0, y: 0, width: canvasW, height: canvasH)
    let baseGrad = NSGradient(starting: washiTopLeft, ending: washiBottomRight)!
    baseGrad.draw(in: fullRect, angle: -35)

    // 2. Delicate Watercolor Corner Washes
    let topRightWash = NSGradient(colorsAndLocations:
        (asagiTeal.withAlphaComponent(0.11), 0.0),
        (asagiTeal.withAlphaComponent(0.03), 0.55),
        (asagiTeal.withAlphaComponent(0.0), 1.0)
    )!
    topRightWash.draw(
        fromCenter: pointTopDown(x: canvasW - 40, y: 20),
        radius: 0,
        toCenter: pointTopDown(x: canvasW - 40, y: 20),
        radius: 290,
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
    )

    let bottomLeftWash = NSGradient(colorsAndLocations:
        (aiIndigo.withAlphaComponent(0.095), 0.0),
        (aiIndigo.withAlphaComponent(0.025), 0.55),
        (aiIndigo.withAlphaComponent(0.0), 1.0)
    )!
    bottomLeftWash.draw(
        fromCenter: pointTopDown(x: 50, y: canvasH - 10),
        radius: 0,
        toCenter: pointTopDown(x: 50, y: canvasH - 10),
        radius: 270,
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
    )

    // 3. Subtle Japanese Stationery Inner Frame
    let frameRect = rectTopDown(x: 14, y: 14, w: canvasW - 28, h: canvasH - 28)
    let framePath = NSBezierPath(roundedRect: frameRect, xRadius: 18, yRadius: 18)
    washiBorder.withAlphaComponent(0.55).setStroke()
    framePath.lineWidth = 1.0
    framePath.stroke()

    // Subtle floating bubbles in corners
    drawBubble(centerTopDown: NSPoint(x: 64, y: 54), radius: 9, tint: asagiTeal, alpha: 0.32)
    drawBubble(centerTopDown: NSPoint(x: 84, y: 72), radius: 5, tint: aiIndigo, alpha: 0.25)
    drawBubble(centerTopDown: NSPoint(x: 594, y: 62), radius: 11, tint: asagiTeal, alpha: 0.30)
    drawBubble(centerTopDown: NSPoint(x: 572, y: 84), radius: 5.5, tint: matchaSage, alpha: 0.26)
    drawSparkle(centerTopDown: NSPoint(x: 558, y: 50), radius: 6.5, color: aiIndigo.withAlphaComponent(0.32))
    drawSparkle(centerTopDown: NSPoint(x: 102, y: 46), radius: 5.0, color: asagiTeal.withAlphaComponent(0.30))

    // 4. Top Brand Header: Mascot Medallion + PikaRaco Title
    let mascotSize: CGFloat = 94
    let mascotX: CGFloat = 152
    let mascotY: CGFloat = 30
    let mascotRect = rectTopDown(x: mascotX, y: mascotY, w: mascotSize, h: mascotSize)

    // Soft shadow behind medallion
    NSGraphicsContext.saveGraphicsState()
    let medallionShadow = NSShadow()
    medallionShadow.shadowColor = aiIndigo.withAlphaComponent(0.14)
    medallionShadow.shadowBlurRadius = 14
    medallionShadow.shadowOffset = NSSize(width: 0, height: -4)
    medallionShadow.set()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: mascotRect).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Clip and draw mascot image inside medallion
    if let mascotImage = NSImage(contentsOfFile: mascotPath) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: mascotRect).addClip()
        let zoom: CGFloat = 1.04
        let drawW = mascotSize * zoom
        let drawH = mascotSize * zoom
        let drawRect = NSRect(
            x: mascotRect.midX - drawW / 2.0,
            y: mascotRect.midY - drawH / 2.0 - 2.0,
            width: drawW,
            height: drawH
        )
        mascotImage.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Crisp double ring around medallion (harmonizing terracotta + indigo)
    let terracotta = NSColor(srgbRed: 0.71, green: 0.286, blue: 0.169, alpha: 1.0) // #B5492B
    let ringOuter = NSBezierPath(ovalIn: mascotRect.insetBy(dx: -3, dy: -3))
    terracotta.withAlphaComponent(0.18).setStroke()
    ringOuter.lineWidth = 1.0
    ringOuter.stroke()

    let ringInner = NSBezierPath(ovalIn: mascotRect)
    terracotta.withAlphaComponent(0.32).setStroke()
    ringInner.lineWidth = 1.5
    ringInner.stroke()

    // Brand Title + Katakana & Version Pills + Tagline
    let textX: CGFloat = 264
    let titleFont = roundedFont(size: 31, weight: .bold)
    let titleSize = drawText("PikaRaco", font: titleFont, color: sumiPrimary, originTopDown: NSPoint(x: textX, y: 40))

    // Katakana pill next to title
    let pillFont = NSFont(name: "HiraginoSans-W6", size: 11) ?? roundedFont(size: 11, weight: .semibold)
    let pillText = "ピカラコ"
    let pillAttr = NSAttributedString(string: pillText, attributes: [.font: pillFont, .foregroundColor: aiIndigo])
    let pillTextSize = pillAttr.size()
    let pillW = pillTextSize.width + 16
    let pillH: CGFloat = 21
    let pillX = textX + titleSize.width + 10
    let pillY: CGFloat = 49
    let pillRect = rectTopDown(x: pillX, y: pillY, w: pillW, h: pillH)
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2)
    aiIndigo.withAlphaComponent(0.11).setFill()
    pillPath.fill()
    aiIndigo.withAlphaComponent(0.22).setStroke()
    pillPath.lineWidth = 0.8
    pillPath.stroke()
    _ = drawText(pillText, font: pillFont, color: aiIndigo, originTopDown: NSPoint(x: pillX + 8, y: pillY + 4.5))

    // Version badge
    let verFont = roundedFont(size: 10.5, weight: .semibold)
    let verText = "v\(versionText)"
    let verAttr = NSAttributedString(string: verText, attributes: [.font: verFont, .foregroundColor: matchaSage])
    let verSize = verAttr.size()
    let verW = verSize.width + 14
    let verX = pillX + pillW + 6
    let verRect = rectTopDown(x: verX, y: pillY, w: verW, h: pillH)
    let verPath = NSBezierPath(roundedRect: verRect, xRadius: pillH / 2, yRadius: pillH / 2)
    matchaSage.withAlphaComponent(0.12).setFill()
    verPath.fill()
    _ = drawText(verText, font: verFont, color: matchaSage, originTopDown: NSPoint(x: verX + 7, y: pillY + 4))

    // Tagline below title
    let taglineFont = roundedFont(size: 13.5, weight: .medium)
    _ = drawText("Keep it pikapika.  ·  Tiny paws, tidy Mac.", font: taglineFont, color: sumiSecondary, originTopDown: NSPoint(x: textX, y: 82))

    // Subtle sub-description
    let subFont = NSFont(name: "PingFangTC-Regular", size: 11.5) ?? NSFont.systemFont(ofSize: 11.5, weight: .regular)
    _ = drawText("日系清雅 macOS 系統清理與即時守護工具", font: subFont, color: sumiTertiary, originTopDown: NSPoint(x: textX, y: 103))

    // 5. Delicate Hairline Divider with Center Sparkle (y = 144)
    let divY: CGFloat = 144
    let leftDiv = NSBezierPath()
    leftDiv.move(to: pointTopDown(x: 48, y: divY))
    leftDiv.line(to: pointTopDown(x: canvasW / 2 - 18, y: divY))
    washiBorder.withAlphaComponent(0.75).setStroke()
    leftDiv.lineWidth = 0.9
    leftDiv.stroke()

    let rightDiv = NSBezierPath()
    rightDiv.move(to: pointTopDown(x: canvasW / 2 + 18, y: divY))
    rightDiv.line(to: pointTopDown(x: canvasW - 48, y: divY))
    rightDiv.lineWidth = 0.9
    rightDiv.stroke()

    drawSparkle(centerTopDown: NSPoint(x: canvasW / 2, y: divY), radius: 7.5, color: aiIndigo.withAlphaComponent(0.45))

    // 6. Drop-Zone Cards (Left: PikaRaco.app @ x=175, Right: Applications @ x=485, Center Y = 258)
    let cardW: CGFloat = 172
    let cardH: CGFloat = 172
    let cardY: CGFloat = 170
    let leftCardX: CGFloat = 175 - cardW / 2.0   // 89 .. 261
    let rightCardX: CGFloat = 485 - cardW / 2.0  // 399 .. 571

    // Left Card (Source App Card — elevated Washi paper)
    let leftCardRect = rectTopDown(x: leftCardX, y: cardY, w: cardW, h: cardH)
    NSGraphicsContext.saveGraphicsState()
    let cardShadow = NSShadow()
    cardShadow.shadowColor = NSColor.black.withAlphaComponent(0.055)
    cardShadow.shadowBlurRadius = 16
    cardShadow.shadowOffset = NSSize(width: 0, height: -5)
    cardShadow.set()
    washiCardFill.setFill()
    NSBezierPath(roundedRect: leftCardRect, xRadius: 26, yRadius: 26).fill()
    NSGraphicsContext.restoreGraphicsState()

    let leftCardPath = NSBezierPath(roundedRect: leftCardRect, xRadius: 26, yRadius: 26)
    washiBorder.withAlphaComponent(0.85).setStroke()
    leftCardPath.lineWidth = 1.1
    leftCardPath.stroke()

    // Right Card (Drop Target Card — tinted dashed Washi target)
    let rightCardRect = rectTopDown(x: rightCardX, y: cardY, w: cardW, h: cardH)
    let rightCardPath = NSBezierPath(roundedRect: rightCardRect, xRadius: 26, yRadius: 26)
    aiIndigo.withAlphaComponent(0.055).setFill()
    rightCardPath.fill()
    aiIndigo.withAlphaComponent(0.36).setStroke()
    rightCardPath.lineWidth = 1.6
    let dashPattern: [CGFloat] = [6.5, 5.5]
    rightCardPath.setLineDash(dashPattern, count: 2, phase: 0)
    rightCardPath.stroke()

    // Small subtle top label inside each card ("Step 1" / "Step 2" or minimal Japanese tags)
    let stepFont = roundedFont(size: 10, weight: .semibold)
    _ = drawText("APP", font: stepFont, color: sumiTertiary.withAlphaComponent(0.85), originTopDown: NSPoint(x: 175, y: cardY + 11), centeredX: true)
    _ = drawText("DROP HERE", font: stepFont, color: aiIndigo.withAlphaComponent(0.70), originTopDown: NSPoint(x: 485, y: cardY + 11), centeredX: true)

    // 7. Center Curved Drag Arrow + Sparkles + Pill Caption
    let arrowCenterX: CGFloat = canvasW / 2.0
    let arrowStart = pointTopDown(x: 279, y: 254)
    let arrowEnd   = pointTopDown(x: 381, y: 254)
    let arrowCtrl  = pointTopDown(x: arrowCenterX, y: 224)

    // Draw smooth gradient-feel curved shaft
    let shaftPath = NSBezierPath()
    shaftPath.move(to: arrowStart)
    shaftPath.curve(
        to: arrowEnd,
        controlPoint1: NSPoint(x: arrowStart.x + 30, y: arrowCtrl.y),
        controlPoint2: NSPoint(x: arrowEnd.x - 30, y: arrowCtrl.y)
    )
    shaftPath.lineWidth = 3.2
    shaftPath.lineCapStyle = .round
    let arrowDash: [CGFloat] = [0.1, 0] // solid smooth curve
    _ = arrowDash
    aiIndigo.withAlphaComponent(0.82).setStroke()
    shaftPath.stroke()

    // Arrowhead angled nicely along the curve tangent at arrowEnd
    let headPath = NSBezierPath()
    headPath.move(to: NSPoint(x: arrowEnd.x - 11, y: arrowEnd.y + 8))
    headPath.line(to: arrowEnd)
    headPath.line(to: NSPoint(x: arrowEnd.x - 12, y: arrowEnd.y - 6))
    headPath.lineWidth = 3.2
    headPath.lineCapStyle = .round
    headPath.lineJoinStyle = .round
    asagiTeal.withAlphaComponent(0.92).setStroke()
    headPath.stroke()

    // Tiny sparkles dancing above the drag curve
    drawSparkle(centerTopDown: NSPoint(x: arrowCenterX - 6, y: 215), radius: 6.5, color: asagiTeal.withAlphaComponent(0.75))
    drawSparkle(centerTopDown: NSPoint(x: arrowCenterX + 14, y: 223), radius: 4.2, color: aiIndigo.withAlphaComponent(0.55))

    // Center drag hint pill
    let hintFont = NSFont(name: "PingFangTC-Semibold", size: 11) ?? NSFont.systemFont(ofSize: 11, weight: .semibold)
    let hintText = "拖曳至此安裝"
    let hintAttr = NSAttributedString(string: hintText, attributes: [.font: hintFont, .foregroundColor: aiIndigo])
    let hintSize = hintAttr.size()
    let hintW = hintSize.width + 20
    let hintH: CGFloat = 23
    let hintRect = rectTopDown(x: arrowCenterX - hintW / 2.0, y: 274, w: hintW, h: hintH)
    let hintPath = NSBezierPath(roundedRect: hintRect, xRadius: hintH / 2.0, yRadius: hintH / 2.0)
    aiIndigo.withAlphaComponent(0.10).setFill()
    hintPath.fill()
    aiIndigo.withAlphaComponent(0.20).setStroke()
    hintPath.lineWidth = 0.8
    hintPath.stroke()
    _ = drawText(hintText, font: hintFont, color: aiIndigo, originTopDown: NSPoint(x: arrowCenterX, y: 278.5), centeredX: true)

    // 8. Bottom Calm Instruction Strip
    let footMainFont = NSFont(name: "PingFangTC-Medium", size: 12.5) ?? NSFont.systemFont(ofSize: 12.5, weight: .medium)
    _ = drawText(
        "將 PikaRaco 拖曳至右側 Applications 資料夾即可完成安裝",
        font: footMainFont,
        color: sumiSecondary,
        originTopDown: NSPoint(x: canvasW / 2.0, y: 368),
        centeredX: true
    )

    let footSubFont = NSFont(name: "PingFangTC-Regular", size: 10.5) ?? NSFont.systemFont(ofSize: 10.5, weight: .regular)
    _ = drawText(
        "掃描預覽 · 預設移至垃圾桶 · Universal（Apple Silicon + Intel）",
        font: footSubFont,
        color: sumiTertiary,
        originTopDown: NSPoint(x: canvasW / 2.0, y: 392),
        centeredX: true
    )

    // Optional: Composite realistic Finder icons for visual verification preview
    if includePreviewIcons {
        let iconSize: CGFloat = 96
        let appIconPos = NSPoint(x: 175, y: 250)
        let appsFolderPos = NSPoint(x: 485, y: 250)

        let appIcon: NSImage
        if let bundle = appBundlePath,
           let icns = NSImage(contentsOfFile: "\(bundle)/Contents/Resources/AppIcon.icns") {
            appIcon = icns
        } else if let bundle = appBundlePath, FileManager.default.fileExists(atPath: bundle) {
            appIcon = NSWorkspace.shared.icon(forFile: bundle)
        } else {
            appIcon = NSWorkspace.shared.icon(forFile: "/Applications/Utilities/Terminal.app")
        }
        let appRect = rectTopDown(
            x: appIconPos.x - iconSize / 2.0,
            y: appIconPos.y - iconSize / 2.0,
            w: iconSize,
            h: iconSize
        )
        appIcon.draw(in: appRect)

        let appsIcon = NSWorkspace.shared.icon(forFile: "/Applications")
        let appsRect = rectTopDown(
            x: appsFolderPos.x - iconSize / 2.0,
            y: appsFolderPos.y - iconSize / 2.0,
            w: iconSize,
            h: iconSize
        )
        appsIcon.draw(in: appsRect)

        let labelFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        _ = drawText("PikaRaco.app", font: labelFont, color: sumiPrimary, originTopDown: NSPoint(x: appIconPos.x, y: appIconPos.y + iconSize / 2.0 + 7), centeredX: true)
        _ = drawText("Applications", font: labelFont, color: sumiPrimary, originTopDown: NSPoint(x: appsFolderPos.x, y: appsFolderPos.y + iconSize / 2.0 + 7), centeredX: true)
    }

    NSGraphicsContext.restoreGraphicsState()
    return cg.makeImage()!
}

func saveOpaquePNG(_ image: CGImage, dpi: CGFloat, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "DMGBackground", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi,
        kCGImagePropertyHasAlpha: false
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "DMGBackground", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to write PNG"])
    }
}

let img2x = renderDMGBackground(scale: 2.0, includePreviewIcons: false)
try saveOpaquePNG(img2x, dpi: 144.0, to: outRetinaPath)

if let previewPath {
    let previewImg = renderDMGBackground(scale: 2.0, includePreviewIcons: true)
    try saveOpaquePNG(previewImg, dpi: 144.0, to: previewPath)
}

print("Generated opaque 24-bit sRGB 144-DPI DMG background PNG successfully.")
