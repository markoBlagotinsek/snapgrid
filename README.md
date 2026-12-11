# Snapgrid

Window zones and keyboard tiling for macOS.

**[⬇ Download Snapgrid for macOS](https://github.com/markoBlagotinsek/snapgrid/releases/latest/download/Snapgrid.dmg)** · Apple silicon, macOS 14 or later · [all releases](https://github.com/markoBlagotinsek/snapgrid/releases) · [all three apps](https://markoblagotinsek.github.io/apps/)

- **Zones:** draw your own layout for each display (Edit Zones…), or start from a preset: Single Zone, 2 Columns, 3 Columns, 2×2 Grid, Priority.
- **Snapping:** start dragging a window, hold ⇧, and drop it into a zone.
- **Shortcuts** (same as Rectangle's defaults): ⌃⌥ arrows for halves (press again for ⅔ and ⅓), ⌃⌥ U I J K for corners, ⌃⌥ D F G for thirds, ⌃⌥ E T for two-thirds, ⌃⌥↩ maximize, ⌃⌥C center, ⌃⌥ = / - larger and smaller, ⌃⌥⌫ restore, ⌃⌥⌘ ← → to another display.
- **Gaps:** set the space between windows and at screen edges separately; displays with a single zone can fill edge to edge.
- Starts at login.

## Install

Download `Snapgrid.dmg` from the [latest release](https://github.com/markoBlagotinsek/snapgrid/releases/latest), open it and drag **Snapgrid** onto the **Applications** folder in the window that appears, then open it from Applications. If you open it from anywhere else, Snapgrid offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

Snapgrid is signed with a local, self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on another Mac. Go to System Settings → Privacy & Security and click **Open Anyway** next to the message about Snapgrid. It runs on Apple silicon Macs with macOS 14 or later.

## Build

Needs the Xcode Command Line Tools (no Xcode). macOS 14 or later, Apple silicon.

```bash
./build.sh            # builds build/Snapgrid.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Snapgrid.dmg, the drag-to-Applications installer
```

Grant **Accessibility** in System Settings → Privacy & Security.

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds; otherwise it signs ad hoc and macOS asks again after each build. Set `SIGNING_NAME` to use another identity.

## Credits

Toolbar and app icons from [Lucide](https://lucide.dev) (ISC license).
