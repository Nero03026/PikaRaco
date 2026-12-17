#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PikaRaco"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
VOLUME_NAME="${APP_NAME} ${VERSION}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DIST_DIR="$BUILD_DIR/dist"
STAGING_DIR="$BUILD_DIR/dmg-staging"
RW_DMG="$BUILD_DIR/${APP_NAME}-${VERSION}-temp.dmg"
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-Universal.dmg"
ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-Universal.zip"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"

DMG_RES_DIR="$ROOT_DIR/Resources/dmg"
MASCOT_IMG="$ROOT_DIR/Resources/AppIcon-source.png"
if [[ ! -f "$MASCOT_IMG" ]]; then
    MASCOT_IMG="$DMG_RES_DIR/pikaraco_mascot.jpg"
fi
BG_PNG="$DMG_RES_DIR/dmg_background.png"

DEVELOPER_ID="${DEVELOPER_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
SKIP_APP_BUILD="${SKIP_APP_BUILD:-0}"

MOUNT_DEVICE=""
cleanup() {
    if [[ -n "${MOUNT_DEVICE:-}" ]]; then
        hdiutil detach "$MOUNT_DEVICE" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DEVICE" -force -quiet 2>/dev/null || true
    fi
    rm -f "$RW_DMG"
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

if [[ "$SKIP_APP_BUILD" != "1" ]]; then
    echo "==> Step 1: Building fresh Universal Release .app bundle..."
    "$ROOT_DIR/scripts/build_app.sh"
else
    echo "==> Step 1: Skipping app rebuild (SKIP_APP_BUILD=1)..."
fi

echo "==> Step 2: Generating opaque 24-bit sRGB 144-DPI Japanese Washi DMG background..."
mkdir -p "$DMG_RES_DIR"
if [[ -f "$ROOT_DIR/scripts/generate_dmg_bg.swift" && -f "$MASCOT_IMG" ]]; then
    swift "$ROOT_DIR/scripts/generate_dmg_bg.swift" "$MASCOT_IMG" "$BG_PNG" "$VERSION"
fi

echo "==> Step 3: Preparing staging folder..."
rm -rf "$STAGING_DIR" "$DIST_DIR" "$RW_DMG"
mkdir -p "$STAGING_DIR/.background" "$DIST_DIR"

ditto "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

if [[ -f "$BG_PNG" ]]; then
    cp "$BG_PNG" "$STAGING_DIR/.background/background.png"
fi

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
elif [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

echo "==> Step 4: Creating temporary read-write DMG and configuring Finder layout..."
# Ensure any stale volume with the same name is detached first
if [[ -d "/Volumes/$VOLUME_NAME" ]]; then
    hdiutil detach "/Volumes/$VOLUME_NAME" -quiet 2>/dev/null || true
fi

STAGING_KB="$(du -sk "$STAGING_DIR" | awk '{print $1}')"
DMG_MB=$(( (STAGING_KB / 1024) + 32 ))

hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -size "${DMG_MB}m" \
    -fs HFS+ \
    -format UDRW \
    -ov \
    "$RW_DMG"

ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DEVICE="$(echo "$ATTACH_OUTPUT" | awk '/Apple_HFS|GUID_partition_scheme/ {if ($1 ~ /^\/dev\/disk/) {dev=$1}} END {print dev}')"
MOUNT_DIR="$(echo "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -z "$MOUNT_DIR" || ! -d "$MOUNT_DIR" ]]; then
    echo "Error: Failed to determine mounted DMG path."
    echo "$ATTACH_OUTPUT"
    exit 1
fi

echo "    Mounted at: $MOUNT_DIR ($MOUNT_DEVICE)"

# Mark hidden background folder & custom volume icon
chflags hidden "$MOUNT_DIR/.background" 2>/dev/null || true
if [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]]; then
    chflags hidden "$MOUNT_DIR/.VolumeIcon.icns" 2>/dev/null || true
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    elif xcrun -f SetFile >/dev/null 2>&1; then
        xcrun SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    fi
fi

# Style the Finder window (660x440 content area + 28px titlebar)
osascript <<EOF
tell application "Finder"
    tell disk "$VOLUME_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 860, 608}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.png"
        set position of item "${APP_NAME}.app" of container window to {175, 250}
        set position of item "Applications" of container window to {485, 250}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF

# Remove Spotlight/fsevents artifacts and flush .DS_Store to disk
rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" 2>/dev/null || true
sync
sleep 1

echo "==> Step 5: Detaching temporary DMG and converting to compressed UDZO..."
for attempt in 1 2 3 4 5; do
    if hdiutil detach "$MOUNT_DEVICE" -quiet 2>/dev/null; then
        MOUNT_DEVICE=""
        break
    fi
    sleep 1
done

if [[ -n "$MOUNT_DEVICE" ]]; then
    hdiutil detach "$MOUNT_DEVICE" -force -quiet
    MOUNT_DEVICE=""
fi

hdiutil convert "$RW_DMG" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -ov \
    -o "$DMG_PATH"

rm -f "$RW_DMG"

if [[ -n "$DEVELOPER_ID" ]]; then
    echo "==> Signing DMG with Developer ID..."
    codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG_PATH"
fi

if [[ -n "$NOTARY_PROFILE" && -n "$DEVELOPER_ID" ]]; then
    echo "==> Submitting DMG for Apple Notarization (profile: $NOTARY_PROFILE)..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
fi

echo "==> Step 6: Creating macOS-safe ZIP archive..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> Step 7: Verifying DMG and generating SHA-256 checksums..."
hdiutil verify "$DMG_PATH"
(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")" > "$CHECKSUM_PATH"
)

echo ""
echo "==> Packaging complete!"
ls -lh "$DIST_DIR"
echo ""
cat "$CHECKSUM_PATH"
