import AppKit

/// Window layouts reachable by keyboard. Shortcuts for them live in Shortcuts.swift.
enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, maximizeHeight, center, larger, smaller, restore
    case nextDisplay, previousDisplay

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .firstThird: return "First Third"
        case .centerThird: return "Center Third"
        case .lastThird: return "Last Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .maximize: return "Maximize"
        case .maximizeHeight: return "Maximize Height"
        case .center: return "Center"
        case .larger: return "Make Larger"
        case .smaller: return "Make Smaller"
        case .restore: return "Restore"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        }
    }
}

/// Applies layouts to windows and remembers each window's own frame so "Restore" can undo.
@MainActor
final class WindowActions {
    static let shared = WindowActions()

    private var savedFrames: [CGWindowID: CGRect] = [:]   // frame before Snapgrid first touched it
    private var lastSet: [CGWindowID: CGRect] = [:]       // frame Snapgrid last gave it
    private var lastAction: (window: CGWindowID, action: WindowAction, step: Int)?

    /// Halves cycle ½ → ⅔ → ⅓ when the same shortcut is pressed again, like Rectangle.
    private let cycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]

    func perform(_ action: WindowAction) {
        guard let w = WindowMover.focusedWindow(), let current = WindowMover.frame(of: w) else {
            NSSound.beep()
            return
        }
        let wid = WindowManager.windowID(w) ?? 0
        rememberUserFrame(wid, current)

        if action == .restore {
            guard let original = savedFrames[wid] else { return }
            WindowMover.setFrame(w, original)
            savedFrames[wid] = nil
            lastSet[wid] = nil
            lastAction = nil
            return
        }

        var step = 0
        if let last = lastAction, last.window == wid, last.action == action,
           let set = lastSet[wid], set.isClose(to: current) {
            step = last.step + 1
        }
        guard let screen = WindowMover.screen(for: current),
              let layout = frame(for: action, current: current, screen: screen, step: step) else { return }
        let target = withGaps(layout, for: action, on: screen)

        lastSet[wid] = WindowMover.setFrame(w, target) ?? target
        lastAction = (wid, action, step)
    }

    /// Used by zone snapping. `original` is where the window was before the drag started.
    func snap(_ w: AXUIElement, to frame: CGRect, original: CGRect?) {
        let wid = WindowManager.windowID(w) ?? 0
        if let original { rememberUserFrame(wid, original) }
        lastSet[wid] = WindowMover.setFrame(w, frame) ?? frame
        lastAction = nil
    }

    // MARK: layout math (Cocoa coordinates, inside the screen's visible area)

    private func frame(for action: WindowAction, current c: CGRect, screen: NSScreen, step: Int) -> CGRect? {
        let v = WindowMover.usableFrame(screen)
        let f = cycle[step % cycle.count]
        let third = v.width / 3
        switch action {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: v.width * f, height: v.height)
        case .rightHalf: return CGRect(x: v.maxX - v.width * f, y: v.minY, width: v.width * f, height: v.height)
        case .topHalf: return CGRect(x: v.minX, y: v.maxY - v.height * f, width: v.width, height: v.height * f)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height * f)
        case .topLeft: return CGRect(x: v.minX, y: v.midY, width: v.width / 2, height: v.height / 2)
        case .topRight: return CGRect(x: v.midX, y: v.midY, width: v.width / 2, height: v.height / 2)
        case .bottomLeft: return CGRect(x: v.minX, y: v.minY, width: v.width / 2, height: v.height / 2)
        case .bottomRight: return CGRect(x: v.midX, y: v.minY, width: v.width / 2, height: v.height / 2)
        case .firstThird: return CGRect(x: v.minX, y: v.minY, width: third, height: v.height)
        case .centerThird: return CGRect(x: v.minX + third, y: v.minY, width: third, height: v.height)
        case .lastThird: return CGRect(x: v.minX + third * 2, y: v.minY, width: third, height: v.height)
        case .firstTwoThirds: return CGRect(x: v.minX, y: v.minY, width: third * 2, height: v.height)
        case .lastTwoThirds: return CGRect(x: v.minX + third, y: v.minY, width: third * 2, height: v.height)
        case .maximize: return v
        case .maximizeHeight: return CGRect(x: c.minX, y: v.minY, width: c.width, height: v.height)
        case .center:
            let w = min(c.width, v.width), h = min(c.height, v.height)
            return CGRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h)
        case .larger:
            return c.insetBy(dx: -30, dy: -30).intersection(v)
        case .smaller:
            let r = c.insetBy(dx: 30, dy: 30)
            return r.width < 300 || r.height < 200 ? nil : r
        case .nextDisplay, .previousDisplay:
            return frameOnOtherDisplay(c, from: screen, forward: action == .nextDisplay)
        case .restore:
            return nil
        }
    }

    /// Applies the user's window gap (same as zones): an even gap between tiled windows and at screen edges.
    private func withGaps(_ r: CGRect, for action: WindowAction, on screen: NSScreen) -> CGRect {
        guard ZoneStore.innerGap > 0 || ZoneStore.outerGap > 0 else { return r }
        switch action {
        case .center, .larger, .smaller, .nextDisplay, .previousDisplay, .restore:
            return r   // free-floating sizes: leave as computed
        case .maximizeHeight:
            let v = WindowMover.usableFrame(screen)
            let edge = ZoneStore.outerGap
            return CGRect(x: r.minX, y: v.minY + edge, width: r.width, height: v.height - edge * 2)
        default:
            return ZoneStore.padded(r, in: screen)
        }
    }

    /// Same relative position and size on the neighbouring display (ordered left to right).
    private func frameOnOtherDisplay(_ c: CGRect, from screen: NSScreen, forward: Bool) -> CGRect? {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        guard screens.count > 1, let i = screens.firstIndex(of: screen) else { return nil }
        let target = screens[(i + (forward ? 1 : -1) + screens.count) % screens.count]
        let from = WindowMover.usableFrame(screen), to = WindowMover.usableFrame(target)
        let w = min(c.width / from.width * to.width, to.width)
        let h = min(c.height / from.height * to.height, to.height)
        let x = to.minX + (c.minX - from.minX) / from.width * to.width
        let y = to.minY + (c.minY - from.minY) / from.height * to.height
        return CGRect(x: min(max(x, to.minX), to.maxX - w), y: min(max(y, to.minY), to.maxY - h), width: w, height: h)
    }

    /// A window the user moved or resized since Snapgrid last placed it gets a fresh "restore" frame.
    private func rememberUserFrame(_ wid: CGWindowID, _ frame: CGRect) {
        if let set = lastSet[wid], set.isClose(to: frame) { return }
        savedFrames[wid] = frame
    }
}
