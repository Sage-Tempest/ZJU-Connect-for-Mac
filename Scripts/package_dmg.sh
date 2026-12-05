#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ZJU Connect for Mac"
EXEC_NAME="ZJUConnectMac"
VERSION="0.2.20-dev"
BUNDLE_ID="com.zjuconnect.mac"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_STAGING="$DIST_DIR/dmg_staging"
DMG_PATH="$DIST_DIR/ZJU-Connect-for-Mac-v${VERSION}-arm64.dmg"

echo "==> [0/6] Ensuring upstream arm64 binaries are present..."
"$ROOT_DIR/Scripts/fetch_binaries.sh"

echo "==> [1/6] Building release binary (arm64)..."
cd "$ROOT_DIR"
swift build -c release --arch arm64

RELEASE_BIN="$ROOT_DIR/.build/arm64-apple-macosx/release/$EXEC_NAME"
if [[ ! -f "$RELEASE_BIN" ]]; then
  RELEASE_BIN="$ROOT_DIR/.build/release/$EXEC_NAME"
fi
if [[ ! -f "$RELEASE_BIN" ]]; then
  echo "Error: release binary not found" >&2
  exit 1
fi

echo "==> [2/6] Generating macOS AppIcon.icns..."
ICON_WORK="$DIST_DIR/AppIcon.iconset"
ICON_PNG="$DIST_DIR/AppIcon-1024.png"
ICON_ICNS="$DIST_DIR/AppIcon.icns"
cleanup_build_temps() {
  rm -rf "$DMG_STAGING" "$ICON_WORK" "$ICON_PNG" "$ICON_ICNS"
}
trap cleanup_build_temps EXIT
rm -rf "$ICON_WORK" "$ICON_PNG" "$ICON_ICNS"
mkdir -p "$ICON_WORK"

swift "$ROOT_DIR/Scripts/generate_icon.swift" "$ICON_PNG" "$ROOT_DIR/Resources/Icons/AppIconSource.jpeg"
for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$ICON_PNG" --out "$ICON_WORK/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z $sz2 $sz2 "$ICON_PNG" --out "$ICON_WORK/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_WORK" -o "$ICON_ICNS"

echo "==> [3/6] Assembling .app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources/Binaries"
mkdir -p "$APP_BUNDLE/Contents/Resources/Licenses"
mkdir -p "$APP_BUNDLE/Contents/Resources/Icons"

cp "$RELEASE_BIN" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

cp "$ROOT_DIR/Resources/Binaries/zju-connect" "$APP_BUNDLE/Contents/Resources/Binaries/zju-connect"
cp "$ROOT_DIR/Resources/Binaries/weblogin" "$APP_BUNDLE/Contents/Resources/Binaries/weblogin"
chmod +x "$APP_BUNDLE/Contents/Resources/Binaries/zju-connect" "$APP_BUNDLE/Contents/Resources/Binaries/weblogin"

cp "$ROOT_DIR/Resources/Licenses/"* "$APP_BUNDLE/Contents/Resources/Licenses/"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$APP_BUNDLE/Contents/Resources/Licenses/"
cp "$ROOT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/Licenses/LICENSE-ZJU-Connect-for-Mac-LGPL-3.0.txt"
cp "$ICON_ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/Icons/QiushiEagleMascot.jpeg" "$APP_BUNDLE/Contents/Resources/Icons/QiushiEagleMascot.jpeg"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXEC_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> [4/6] Ad-hoc code signing binaries & bundle..."
codesign --force --sign - "$APP_BUNDLE/Contents/Resources/Binaries/zju-connect"
codesign --force --sign - "$APP_BUNDLE/Contents/Resources/Binaries/weblogin"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> [5/6] Creating DMG installer..."
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$DMG_STAGING/THIRD_PARTY_LICENSES.md"

hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "==> [6/6] Cleaning temporary staging files..."
rm -rf "$DMG_STAGING" "$ICON_WORK" "$ICON_PNG"

echo "Done!"
echo "  App Bundle: $APP_BUNDLE"
echo "  DMG Image : $DMG_PATH"
ls -lh "$DMG_PATH"
