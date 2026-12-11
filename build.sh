#!/bin/bash
# Builds Snapgrid.app next to this script. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Snapgrid.app
# macOS ties the Accessibility permission to this ID + the signing certificate below.
BUNDLE_ID="${BUNDLE_ID:-local.Cogitator}"
SIGNING_NAME="${SIGNING_NAME:-Servitor Local Signing}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -framework AppKit -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/Snapgrid"

# App icon (Lucide layout-grid), rendered by the binary itself.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$APP/Contents/MacOS/Snapgrid" --render-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleName</key><string>Snapgrid</string>
  <key>CFBundleDisplayName</key><string>Snapgrid</string>
  <key>CFBundleExecutable</key><string>Snapgrid</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with the local self-signed identity when it exists: a stable signature means macOS keeps the
# Accessibility permission across rebuilds. Falls back to ad-hoc signing.
IDENTITY=$(security find-identity -p codesigning | awk -v n="\"$SIGNING_NAME\"" 'index($0, n) {print $2; exit}')
if [[ -n "$IDENTITY" ]]; then
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "warning: '$SIGNING_NAME' identity not found; ad-hoc signing (permissions reset on each rebuild)"
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Snapgrid || true
  # old name: remove its login item, then the app
  if [[ -x /Applications/Cogitator.app/Contents/MacOS/Cogitator ]]; then
    pkill -x Cogitator || true
    /Applications/Cogitator.app/Contents/MacOS/Cogitator --unregister-login-item || true
    rm -rf /Applications/Cogitator.app
  fi
  rm -rf /Applications/Snapgrid.app
  cp -R "$APP" /Applications/
  open /Applications/Snapgrid.app
  echo "Installed to /Applications and launched"
fi
