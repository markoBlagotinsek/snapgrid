#!/bin/bash
# Builds Snapgrid.app next to this script. Usage: ./build.sh [--install] [--dmg]
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Snapgrid.app
# macOS ties the Accessibility permission to this ID + the signing certificate below.
BUNDLE_ID="${BUNDLE_ID:-local.Snapgrid}"
SIGNING_NAME="${SIGNING_NAME:-Local App Signing}"
VERSION="${VERSION:-0.10.2}"   # shown in Finder's Get Info and at the top of the menu
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -wmo -swift-version 5 -target arm64-apple-macos14.0 \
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
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with the local self-signed identity when it exists: a stable signature means macOS keeps the
# Accessibility permission across rebuilds. Falls back to ad-hoc signing.
# The hardened runtime stops other software from loading code into the app and using its permissions.
IDENTITY=$(security find-identity -p codesigning | awk -v n="\"$SIGNING_NAME\"" 'index($0, n) {print $2; exit}')
if [[ -n "$IDENTITY" ]]; then
  codesign --force --deep --options runtime --sign "$IDENTITY" "$APP"
else
  echo "warning: '$SIGNING_NAME' identity not found; ad-hoc signing (permissions reset on each rebuild)"
  codesign --force --deep --options runtime --sign - "$APP"
fi
echo "Built $APP"

if [[ " $* " == *" --install "* ]]; then
  pkill -x Snapgrid || true
  # Wait for the old copy to quit: the new one exits at once if it still sees it running.
  for _ in {1..50}; do pgrep -x Snapgrid >/dev/null || break; sleep 0.1; done
  rm -rf /Applications/Snapgrid.app
  cp -R "$APP" /Applications/
  # macOS should know only the installed copy, or permissions can attach to the build copy
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
  open /Applications/Snapgrid.app
  echo "Installed to /Applications and launched"
fi

# Installer disk image: build/NAME.dmg opens a window with the app next to an Applications shortcut.
if [[ " $* " == *" --dmg "* ]]; then
  NAME=$(basename "$APP" .app)
  STAGE=build/dmg
  RW=build/rw.dmg
  DMG="build/$NAME.dmg"
  rm -rf "$STAGE" "$RW" "$DMG" && mkdir -p "$STAGE/.background"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  swift tools/dmg-background.swift "$NAME" build/bg.png 1
  swift tools/dmg-background.swift "$NAME" build/bg@2x.png 2
  tiffutil -cathidpicheck build/bg.png build/bg@2x.png -out "$STAGE/.background/background.tiff" >/dev/null
  rm -f build/bg.png build/bg@2x.png

  hdiutil detach "/Volumes/$NAME" -quiet 2>/dev/null || true
  hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
  DEV=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk '/Apple_HFS/ {print $1}')
  # Finder lays out the window (icon size, positions, background). If macOS doesn't allow
  # controlling Finder, the disk image still works, just without the tidy layout.
  osascript <<APPLESCRIPT || echo "warning: couldn't lay out the disk image window (Finder automation not allowed?)"
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "$NAME.app" of container window to {170, 190}
    set position of item "Applications" of container window to {470, 190}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
  SetFile -a V "/Volumes/$NAME/.background" 2>/dev/null || true
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # Leave no copies on record with macOS, or permissions can attach to them.
  "$LSREGISTER" -u "/Volumes/$NAME/$NAME.app" 2>/dev/null || true
  "$LSREGISTER" -u "$STAGE/$NAME.app" 2>/dev/null || true
  sync
  hdiutil detach "$DEV" -quiet
  hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
  rm -rf "$RW" "$STAGE"
  # Finder records copies with macOS a moment late, so sweep once more at the end.
  sleep 2
  for copy in "$APP" "$STAGE/$NAME.app" "/Volumes/$NAME/$NAME.app"; do "$LSREGISTER" -u "$copy" 2>/dev/null || true; done
  echo "Disk image: $DMG"
fi
