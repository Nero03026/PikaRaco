#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PikaRaco"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

# Set UNIVERSAL=0 to build only for current host architecture (faster during local dev)
UNIVERSAL="${UNIVERSAL:-1}"
# Optional: set DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" for public distribution
DEVELOPER_ID="${DEVELOPER_ID:-}"

cd "$ROOT_DIR"

if [[ "$UNIVERSAL" == "1" ]]; then
    echo "==> Building $APP_NAME Universal binary (arm64 + x86_64)..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
    echo "==> Building $APP_NAME (native host architecture)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH"
    exit 1
fi

echo "==> Binary architectures:"
lipo -info "$BIN_PATH"

echo "==> Creating .app bundle at $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# Use prebuilt custom AppIcon.icns if present (regenerating from Resources/AppIcon.png if needed)
if [[ -f "$ROOT_DIR/Resources/AppIcon.png" && ( ! -f "$ROOT_DIR/Resources/AppIcon.icns" || "$ROOT_DIR/Resources/AppIcon.png" -nt "$ROOT_DIR/Resources/AppIcon.icns" ) ]]; then
    echo "==> Generating Resources/AppIcon.icns from Resources/AppIcon.png..."
    python3 - "$ROOT_DIR/Resources/AppIcon.png" "$ROOT_DIR/Resources/AppIcon.icns" <<'PY'
import os, struct, subprocess, sys, tempfile

src, dst = sys.argv[1], sys.argv[2]
entries = [
    (b"icp4", 16),
    (b"ic11", 32),
    (b"icp5", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
]
cache = {}
chunks = []
with tempfile.TemporaryDirectory() as tmp:
    for tag, size in entries:
        if size not in cache:
            if size == 1024:
                with open(src, "rb") as f:
                    cache[size] = f.read()
            else:
                out_png = os.path.join(tmp, f"icon_{size}.png")
                subprocess.run(["sips", "-z", str(size), str(size), src, "--out", out_png],
                               check=True, stdout=subprocess.DEVNULL)
                with open(out_png, "rb") as f:
                    cache[size] = f.read()
        data = cache[size]
        chunks.append(struct.pack(">4sI", tag, 8 + len(data)) + data)
body = b"".join(chunks)
with open(dst, "wb") as f:
    f.write(struct.pack(">4sI", b"icns", 8 + len(body)) + body)
PY
fi

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    echo "==> Embedding custom AppIcon.icns..."
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
if [[ -f "$ROOT_DIR/Resources/AppIcon.png" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.png" "$RESOURCES_DIR/AppIcon.png"
fi
if [[ -f "$ROOT_DIR/Resources/AppIcon-source.png" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon-source.png" "$RESOURCES_DIR/AppIcon-source.png"
fi
if [[ ! -f "$RESOURCES_DIR/AppIcon.icns" ]]; then
    # Fallback: Generate serene Japanese Ai-iro Indigo & Asagi Teal AppIcon.icns
    ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"

    swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let iconsetPath = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let roundedRect = rect.insetBy(dx: inset, dy: inset)
    let cornerRadius = px * 0.22

    let path = NSBezierPath(roundedRect: roundedRect, xRadius: cornerRadius, yRadius: cornerRadius)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.27, green: 0.42, blue: 0.56, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.30, green: 0.54, blue: 0.60, alpha: 1.0)
    )!
    gradient.draw(in: path, angle: -45)

    let ringInset = px * 0.21
    let ringRect = rect.insetBy(dx: ringInset, dy: ringInset)
    let ringPath = NSBezierPath(ovalIn: ringRect)
    NSColor(calibratedWhite: 1.0, alpha: 0.25).setStroke()
    ringPath.lineWidth = max(1.0, px * 0.025)
    ringPath.stroke()

    if let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: px * 0.36, weight: .medium)
            .applying(.init(hierarchicalColor: NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.96, alpha: 1.0)))
        if let styled = symbol.withSymbolConfiguration(config) {
            let symSize = styled.size
            let drawRect = NSRect(
                x: (px - symSize.width) / 2.0,
                y: (px - symSize.height) / 2.0,
                width: symSize.width,
                height: symSize.height
            )
            styled.draw(in: drawRect)
        }
    }

    NSGraphicsContext.restoreGraphicsState()

    if let pngData = rep.representation(using: .png, properties: [:]) {
        try pngData.write(to: URL(fileURLWithPath: "\(iconsetPath)/\(filename)"))
    }
}
SWIFT

    if command -v iconutil >/dev/null 2>&1; then
        iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
    fi
    rm -rf "$ICONSET_DIR"
fi

if [[ -n "$DEVELOPER_ID" ]]; then
    echo "==> Code signing with Developer ID ($DEVELOPER_ID) + Hardened Runtime..."
    codesign --force --deep --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP_BUNDLE"
else
    echo "==> Ad-hoc code signing $APP_BUNDLE (local/personal distribution)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Done! App bundle created at:"
echo "    $APP_BUNDLE"
