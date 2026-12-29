#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="$ROOT_DIR/macos/Arachnid"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Arachnid.app"
DMG_PATH="$DIST_DIR/Arachnid-v0.2-macOS-arm64.dmg"
INSTALL_TO_APPS="${INSTALL_TO_APPS:-1}"

echo "🕷️  Building standalone Arachnid.app (macOS)..."

mkdir -p "$DIST_DIR"
rm -rf "$APP_DIR" "$DMG_PATH"

# 1. Compile Release Swift binary
cd "$MACOS_DIR"
swift build -c release --disable-sandbox
BIN_PATH="$MACOS_DIR/.build/release/Arachnid"

# 2. Generate crisp macOS .icns app icon
ICON_TMP="$DIST_DIR/.icon_tmp"
rm -rf "$ICON_TMP"
mkdir -p "$ICON_TMP/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICON_TMP/icon_1024.png"

for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$ICON_TMP/icon_1024.png" --out "$ICON_TMP/AppIcon.iconset/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z "$sz2" "$sz2" "$ICON_TMP/icon_1024.png" --out "$ICON_TMP/AppIcon.iconset/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_TMP/AppIcon.iconset" -o "$ICON_TMP/AppIcon.icns" 2>/dev/null || python3 - "$ICON_TMP/AppIcon.iconset" "$ICON_TMP/AppIcon.icns" <<'PY'
import pathlib, struct, sys

iconset = pathlib.Path(sys.argv[1])
out_icns = pathlib.Path(sys.argv[2])
mapping = [
    (b"icp4", "icon_16x16.png"),
    (b"ic11", "icon_16x16@2x.png"),
    (b"icp5", "icon_32x32.png"),
    (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"),
    (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"),
    (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"),
    (b"ic10", "icon_512x512@2x.png"),
]
chunks = []
for fourcc, fname in mapping:
    data = (iconset / fname).read_bytes()
    chunks.append(fourcc + struct.pack(">I", 8 + len(data)) + data)
body = b"".join(chunks)
out_icns.write_bytes(b"icns" + struct.pack(">I", 8 + len(body)) + body)
print(f"✓ Packed {out_icns} ({len(body) + 8} bytes)")
PY

# 3. Assemble Arachnid.app bundle
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Arachnid"
cp "$ICON_TMP/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>Arachnid</string>
  <key>CFBundleDisplayName</key>
  <string>Arachnid</string>
  <key>CFBundleIdentifier</key>
  <string>dev.alizhan.arachnid</string>
  <key>CFBundleVersion</key>
  <string>0.2.0</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.0</string>
  <key>CFBundleExecutable</key>
  <string>Arachnid</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>ArachnidRepoRoot</key>
  <string>${ROOT_DIR}</string>
</dict>
</plist>
EOF

# Ad-hoc code sign for smooth local macOS execution
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

# Clean temp icon files
rm -rf "$ICON_TMP"

# 4. Create distributable DMG installer (like mind-os releases)
DMG_STAGE="$DIST_DIR/.dmg_stage"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/Arachnid.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "Arachnid" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$DMG_STAGE"

echo "✅ Built: $APP_DIR"
echo "✅ Built: $DMG_PATH"

# 5. Install into /Applications if requested
if [ "$INSTALL_TO_APPS" = "1" ]; then
  rm -rf "/Applications/Arachnid.app"
  cp -R "$APP_DIR" "/Applications/Arachnid.app"
  echo "✅ Installed to /Applications/Arachnid.app (open via Spotlight or Dock!)"
fi
