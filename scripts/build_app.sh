#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="$ROOT_DIR/macos/AliSpi"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/AliSpi.app"
VERSION="$(sed -n 's/^__version__ = "\(.*\)"/\1/p' "$ROOT_DIR/backend/alispi/__init__.py")"
DMG_PATH="$DIST_DIR/AliSpi-v$VERSION-macOS-$(uname -m).dmg"
INSTALL_TO_APPS="${INSTALL_TO_APPS:-1}"

echo "🕷️  Building standalone AliSpi.app (macOS)..."

mkdir -p "$DIST_DIR"
rm -rf "$APP_DIR" "$DMG_PATH"

# 1. Compile Release Swift binary
cd "$MACOS_DIR"
swift build -c release --disable-sandbox
BIN_PATH="$MACOS_DIR/.build/release/AliSpi"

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

# 3. Assemble AliSpi.app bundle
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/AliSpi"
cp "$ICON_TMP/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

# Bundle the backend with its own Python, so the app works on a Mac without Python, Homebrew or this repo
echo "→ Bundling Python and backend..."
RES_DIR="$APP_DIR/Contents/Resources"
TOOLS_DIR="$DIST_DIR/.tools"
if [ ! -x "$TOOLS_DIR/bin/uv" ]; then
  python3 -m venv "$TOOLS_DIR"
  "$TOOLS_DIR/bin/pip" install -q "uv==0.14.0"
fi
UV="$TOOLS_DIR/bin/uv"
PY_STORE="$DIST_DIR/.python"
"$UV" python install --install-dir "$PY_STORE" --no-bin 3.12
PY_SRC="$(find "$PY_STORE" -maxdepth 1 -type d -name 'cpython-3.12.*' | sort | tail -1)"
cp -R "$PY_SRC" "$RES_DIR/python"
"$UV" pip install --quiet --python "$RES_DIR/python/bin/python3" --break-system-packages -r "$ROOT_DIR/backend/requirements.txt"
mkdir -p "$RES_DIR/backend"
cp -R "$ROOT_DIR/backend/alispi" "$ROOT_DIR/backend/run_server.py" "$RES_DIR/backend/"
find "$RES_DIR" -name __pycache__ -type d -prune -exec rm -rf {} +

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>AliSpi</string>
  <key>CFBundleDisplayName</key>
  <string>AliSpi</string>
  <key>CFBundleIdentifier</key>
  <string>dev.alizhan.alispi</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleExecutable</key>
  <string>AliSpi</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>AliSpiRepoRoot</key>
  <string>${ROOT_DIR}</string>
</dict>
</plist>
EOF

# Ad-hoc code sign for smooth local macOS execution
codesign --force --deep --sign - "$APP_DIR"

# Clean temp icon files
rm -rf "$ICON_TMP"

# 4. Create distributable DMG installer (like mind-os releases)
DMG_STAGE="$DIST_DIR/.dmg_stage"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/AliSpi.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "AliSpi" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$DMG_STAGE"

echo "✅ Built: $APP_DIR"
echo "✅ Built: $DMG_PATH"

# 5. Install into /Applications if requested
if [ "$INSTALL_TO_APPS" = "1" ]; then
  rm -rf "/Applications/AliSpi.app"
  cp -R "$APP_DIR" "/Applications/AliSpi.app"
  echo "✅ Installed to /Applications/AliSpi.app (open via Spotlight or Dock!)"
fi
