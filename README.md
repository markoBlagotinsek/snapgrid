# Snapgrid

Window zones and keyboard tiling for macOS.

- **Zones:** draw your own layout for each display (Edit Zones…), or start from a preset: Single Zone, 2 Columns, 3 Columns, 2×2 Grid, Priority.
- **Snapping:** start dragging a window, hold ⇧, and drop it into a zone.
- **Shortcuts** (same as Rectangle's defaults): ⌃⌥ arrows for halves (press again for ⅔ and ⅓), ⌃⌥ U I J K for corners, ⌃⌥ D F G for thirds, ⌃⌥ E T for two-thirds, ⌃⌥↩ maximize, ⌃⌥C center, ⌃⌥ = / - larger and smaller, ⌃⌥⌫ restore, ⌃⌥⌘ ← → to another display.
- **Gaps:** set the space between windows and at screen edges separately; displays with a single zone can fill edge to edge.
- Starts at login.

## Build

Needs the Xcode Command Line Tools (no Xcode). macOS 14 or later, Apple silicon.

```bash
./build.sh            # builds build/Snapgrid.app
./build.sh --install  # also copies it to /Applications and launches it
```

Grant **Accessibility** in System Settings → Privacy & Security.

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds; otherwise it signs ad hoc and macOS asks again after each build. Set `SIGNING_NAME` to use another identity.

## Credits

Toolbar and app icons from [Lucide](https://lucide.dev) (ISC license).
