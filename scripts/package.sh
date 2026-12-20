#!/usr/bin/env bash
set -euo pipefail

APP_NAME="TermiteMac"
BUNDLE_ID="com.omerikinci.termitemac"
VERSION="${1:-1.0.0}"
ARCH="$(uname -m)"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH}.dmg"
ZIP_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH}.zip"

echo "==> Building ${APP_NAME} v${VERSION} (${ARCH}) in release mode..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Ensuring AppIcon.icns exists..."
if [[ ! -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
  swift "$ROOT_DIR/scripts/generate_icon.swift" "$ROOT_DIR/Assets/AppIcon.iconset"
  iconutil -c icns "$ROOT_DIR/Assets/AppIcon.iconset" -o "$ROOT_DIR/Assets/AppIcon.icns"
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$DIST_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
cp "$ROOT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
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
    <string>${VERSION}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 omerikinci. MIT License.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Serial Log File</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.log</string>
                <string>public.plain-text</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Creating ZIP archive: ${ZIP_NAME}..."
(cd "$DIST_DIR" && ditto -c -k --sequesterRsrc --keepParent "${APP_NAME}.app" "$ZIP_NAME")

echo "==> Creating DMG image: ${DMG_NAME}..."
STAGING_DIR="$DIST_DIR/dmg-staging"
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
  -volname "${APP_NAME} ${VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DIST_DIR/$DMG_NAME"

rm -rf "$STAGING_DIR"

echo "==> Computing SHA-256 checksums..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)

echo "==> Done! Artifacts in $DIST_DIR:"
ls -lh "$DIST_DIR/$DMG_NAME" "$DIST_DIR/$ZIP_NAME" "$DIST_DIR/SHA256SUMS.txt"
