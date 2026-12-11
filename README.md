<div align="center">

<img src="assets/icon.png" width="128" height="128" alt="Snapgrid icon">

# Snapgrid

**Window zones and keyboard tiling for macOS.**<br>
Draw your own layout, hold <kbd>⇧</kbd> while dragging a window to drop it into a zone, or tile from the keyboard.

[![Download Snapgrid](https://img.shields.io/badge/Download-Snapgrid.dmg-1d1d1f?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/markoBlagotinsek/snapgrid/releases/latest/download/Snapgrid.dmg)

[![Latest release](https://img.shields.io/github/v/release/markoBlagotinsek/snapgrid?label=release&color=4c8bf5)](https://github.com/markoBlagotinsek/snapgrid/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-555)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-555)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)

</div>

## Features

- **Zones.** Draw your own layout for each display with **Edit Zones…**, or start from a preset: Single Zone, 2 Columns, 2 Rows, 3 Columns, 2×2 Grid, Priority.
- **Shift-drag snapping.** Start dragging a window, hold <kbd>⇧</kbd>, and drop it into a zone.
- **Keyboard tiling** with shortcuts you can change in **Keyboard Shortcuts…** (defaults below).
- **Gaps.** Set the space between windows and at screen edges separately. Displays with a single zone can fill edge to edge.
- **Lives in the menu bar** and starts at login.

## Shortcuts

By default all shortcuts use <kbd>⌃</kbd><kbd>⌥</kbd> plus the key below. Change, remove or restore any of them in **Keyboard Shortcuts…** in the menu.

| Key | Action |
| --- | --- |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Left, right, top, bottom half (press again for ⅔ and ⅓) |
| <kbd>U</kbd> <kbd>I</kbd> <kbd>J</kbd> <kbd>K</kbd> | Top-left, top-right, bottom-left, bottom-right corner |
| <kbd>D</kbd> <kbd>F</kbd> <kbd>G</kbd> | First, center, last third |
| <kbd>E</kbd> <kbd>T</kbd> | First, last two-thirds |
| <kbd>↩</kbd> | Maximize |
| <kbd>C</kbd> | Center |
| <kbd>=</kbd> <kbd>-</kbd> | Larger, smaller |
| <kbd>⌫</kbd> | Restore |
| <kbd>⌘</kbd> + <kbd>←</kbd> <kbd>→</kbd> | Move to the previous or next display |

## Install

1. [Download **Snapgrid.dmg**](https://github.com/markoBlagotinsek/snapgrid/releases/latest/download/Snapgrid.dmg) and open it.
2. Drag **Snapgrid** onto **Applications**, then open it from Applications.
3. From the menu bar icon, choose **Grant Accessibility…**, drag Snapgrid into the list and switch it on. Snapgrid needs Accessibility to move and resize windows.

> [!NOTE]
> Snapgrid is signed with a self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on a new Mac. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to the message about Snapgrid.

> [!TIP]
> Opened Snapgrid from the disk image or a download folder? It offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

## Build from source

Needs the Xcode Command Line Tools (Xcode itself isn't required).

```bash
./build.sh            # builds build/Snapgrid.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Snapgrid.dmg, the drag-to-Applications installer
```

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds. Otherwise it signs ad hoc, and macOS asks for permissions again after each build. Set `SIGNING_NAME` to use another identity, and `VERSION` to change the version number.

## Credits

Toolbar and app icons from [Lucide](https://lucide.dev) (ISC license).
