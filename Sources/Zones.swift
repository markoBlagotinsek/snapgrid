import AppKit
import os

private let log = Logger(subsystem: "local.Snapgrid", category: "zones")

// MARK: - Storage

/// Zones per display, saved as fractions (0…1) of the display's visible area so they survive
/// resolution changes. Displays are told apart by their hardware UUID.
@MainActor
enum ZoneStore {
    enum Preset: String, CaseIterable {
        case single = "Single Zone", twoColumns = "2 Columns", twoRows = "2 Rows", threeColumns = "3 Columns", grid = "2×2 Grid", priority = "Priority"

        var zones: [CGRect] {
            switch self {
            case .single: return [CGRect(x: 0, y: 0, width: 1, height: 1)]
            case .twoColumns: return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
            // AppKit y grows upward: the first zone (number 1) is the top half.
            case .twoRows: return [CGRect(x: 0, y: 0.5, width: 1, height: 0.5), CGRect(x: 0, y: 0, width: 1, height: 0.5)]
            case .threeColumns: return (0..<3).map { CGRect(x: CGFloat($0) / 3, y: 0, width: 1.0 / 3, height: 1) }
            case .grid: return [CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
                                CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)]
            case .priority: return [CGRect(x: 0, y: 0, width: 0.25, height: 1), CGRect(x: 0.25, y: 0, width: 0.5, height: 1),
                                    CGRect(x: 0.75, y: 0, width: 0.25, height: 1)]
            }
        }
    }

    /// Zones for a display in screen coordinates. Ultrawide displays default to Priority, others to 2 columns.
    static func zones(for screen: NSScreen) -> [CGRect] {
        let stored = UserDefaults.standard.array(forKey: key(screen)) as? [[Double]]
        let normalized = stored?.compactMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
            ?? defaultPreset(for: screen).zones
        return normalized.map { absolute($0, in: screen) }
    }

    static func setZones(_ zones: [CGRect], for screen: NSScreen) {
        let normalized = zones.map { relative($0, in: screen) }
        UserDefaults.standard.set(normalized.map { [$0.minX, $0.minY, $0.width, $0.height].map(Double.init) }, forKey: key(screen))
    }

    static func defaultPreset(for screen: NSScreen) -> Preset {
        screen.frame.width / screen.frame.height > 2 ? .priority : .twoColumns
    }

    static func absolute(_ n: CGRect, in screen: NSScreen) -> CGRect {
        let v = WindowMover.usableFrame(screen)
        return CGRect(x: v.minX + n.minX * v.width, y: v.minY + n.minY * v.height,
                      width: n.width * v.width, height: n.height * v.height).integral
    }

    static func relative(_ r: CGRect, in screen: NSScreen) -> CGRect {
        let v = WindowMover.usableFrame(screen)
        return CGRect(x: (r.minX - v.minX) / v.width, y: (r.minY - v.minY) / v.height,
                      width: r.width / v.width, height: r.height / v.height)
    }

    /// Gap presets for the menu (points; used for both kinds of gap).
    static let gapPresets: [(name: String, value: Double)] = [("None", 0), ("Small", 8), ("Medium", 16), ("Large", 24)]

    /// Space between two neighbouring windows.
    static var innerGap: CGFloat { CGFloat(UserDefaults.standard.double(forKey: "gapInner")) }
    /// Space between a window and the screen edge.
    static var outerGap: CGFloat { CGFloat(UserDefaults.standard.double(forKey: "gapOuter")) }

    /// The frame a window gets in a zone or layout: half the inner gap on sides that face another
    /// zone (so neighbours end up exactly `innerGap` apart) and the outer gap on screen edges.
    static func padded(_ zone: CGRect, in screen: NSScreen) -> CGRect {
        let inner = innerGap, outer = outerGap
        guard inner > 0 || outer > 0 else { return zone }
        let v = WindowMover.usableFrame(screen), touch: CGFloat = 2
        func gap(_ atEdge: Bool) -> CGFloat { atEdge ? outer : inner / 2 }
        let left = gap(abs(zone.minX - v.minX) <= touch), right = gap(abs(zone.maxX - v.maxX) <= touch)
        let bottom = gap(abs(zone.minY - v.minY) <= touch), top = gap(abs(zone.maxY - v.maxY) <= touch)
        let r = CGRect(x: zone.minX + left, y: zone.minY + bottom,
                       width: zone.width - left - right, height: zone.height - bottom - top)
        return r.width > 50 && r.height > 50 ? r.integral : zone
    }

    private static func key(_ screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
           let s = CFUUIDCreateString(nil, uuid) as String? {
            return "zones.\(s)"
        }
        return "zones.\(screen.localizedName)"
    }
}

// MARK: - Drawing (shared by the drag overlay and the editor)

enum ZoneStyle {
    static let accent = NSColor.controlAccentColor

    /// Draws one zone in view coordinates. `index` is shown as a big number.
    static func draw(_ r: CGRect, index: Int, highlighted: Bool, selected: Bool = false) {
        let path = NSBezierPath(roundedRect: r.insetBy(dx: 4, dy: 4), xRadius: 10, yRadius: 10)
        (highlighted ? accent.withAlphaComponent(0.45) : NSColor.white.withAlphaComponent(0.10)).setFill()
        path.fill()
        path.lineWidth = selected || highlighted ? 3 : 1.5
        (highlighted || selected ? accent : NSColor.white.withAlphaComponent(0.6)).setStroke()
        path.stroke()

        let number = NSAttributedString(string: "\(index + 1)", attributes: [
            .font: NSFont.systemFont(ofSize: min(72, max(24, min(r.width, r.height) / 4)), weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(highlighted ? 0.95 : 0.6),
        ])
        let s = number.size()
        number.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
    }
}

// MARK: - Overlay shown while ⇧-dragging a window

@MainActor
final class ZoneOverlay {
    private var panel: NSPanel?
    private let view = OverlayView()
    private var shownScreen: NSScreen?

    /// Shows the zones of `screen` (already in screen coordinates). Redraws only what changed.
    func show(on screen: NSScreen, zones: [CGRect], highlighted: Int?) {
        let p = panel ?? makePanel()
        if shownScreen != screen {
            let frame = WindowMover.usableFrame(screen)
            p.setFrame(frame, display: false)
            view.zones = zones.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
            view.highlighted = highlighted
            view.needsDisplay = true
            shownScreen = screen
        } else if view.highlighted != highlighted {
            view.highlighted = highlighted
            view.needsDisplay = true
        }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    /// Hides the overlay and frees its window (and the full-display backing store it holds).
    func hide() {
        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        shownScreen = nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .floating
        p.hidesOnDeactivate = false   // Snapgrid is never the active app while you drag another app's window
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = view
        panel = p
        return p
    }

    private final class OverlayView: NSView {
        var zones: [CGRect] = []
        var highlighted: Int?
        override func draw(_ dirtyRect: NSRect) {
            for (i, z) in zones.enumerated() where z.intersects(dirtyRect) {
                ZoneStyle.draw(z, index: i, highlighted: i == highlighted)
            }
        }
    }
}

// MARK: - ⇧-drag snapping

/// Watches window drags. Holding ⇧ while dragging shows the zones of the display under the
/// mouse; releasing the mouse drops the window into the highlighted zone.
///
/// Mouse-downs happen constantly in every app, so a mouse-down only records where it was. The
/// window under it is looked up (in the window server, which is cheap) on the first drag event,
/// and Accessibility is only asked once that window has really started to move.
@MainActor
final class DragSnapper {
    private var monitors: [Any] = []
    private let overlay = ZoneOverlay()

    private var downPoint: NSPoint?           // Cocoa coordinates
    private var downTime = Date.distantPast
    private var candidate: (id: CGWindowID, pid: pid_t, bounds: CGRect)?   // window-server bounds at mouse-down
    private var gaveUp = false
    private var checks = 0

    private var window: AXUIElement?          // set once a move is confirmed
    private var startFrame: CGRect?           // Cocoa frame before the drag (for Restore)
    private var target: CGRect?

    // Per-drag cache: the zones of the display under the mouse and which one is hit.
    private var zoneScreen: NSScreen?
    private var zones: [CGRect] = []
    private var hit: Int?

    var enabled: Bool { UserDefaults.standard.bool(forKey: "zoneSnapping") }

    /// How long / how many events / how far to keep checking whether a drag moves a window.
    private let maxChecks = 10, maxCheckTime: TimeInterval = 0.15, maxCheckDistance: CGFloat = 20

    func start() {
        guard monitors.isEmpty else { return }
        let add: (NSEvent.EventTypeMask, @escaping @MainActor (NSEvent) -> Void) -> Void = { mask, handler in
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in
                MainActor.assumeIsolated { handler(e) }
            }) { self.monitors.append(m) }
        }
        add(.leftMouseDown) { [weak self] _ in self?.mouseDown() }
        add(.leftMouseDragged) { [weak self] e in self?.dragged(e) }
        add(.leftMouseUp) { [weak self] _ in self?.mouseUp() }
        add(.flagsChanged) { [weak self] e in self?.flagsChanged(e) }
    }

    private func mouseDown() {
        reset()
        guard enabled else { return }
        downPoint = NSEvent.mouseLocation
        downTime = Date()
    }

    private func dragged(_ e: NSEvent) {
        if window == nil {
            guard !gaveUp, let downPoint else { return }
            if candidate == nil {
                candidate = Self.windowUnder(downPoint)
                if candidate == nil { gaveUp = true; return }
            }
            guard let c = candidate else { return }
            checks += 1
            // Only a real window move counts: not selecting text, and not resizing by an edge.
            // The window server's bounds update live during a drag (an app's own frame can lag).
            if let now = Self.serverBounds(c.id), now.origin != c.bounds.origin, now.size == c.bounds.size {
                window = WindowMover.window(pid: c.pid, windowID: c.id)
                guard window != nil else { gaveUp = true; return }
                startFrame = WindowMover.flip(c.bounds)
                log.info("window drag detected after \(self.checks) events")
            } else {
                let p = NSEvent.mouseLocation
                if checks >= maxChecks || Date().timeIntervalSince(downTime) > maxCheckTime
                    || hypot(p.x - downPoint.x, p.y - downPoint.y) > maxCheckDistance {
                    gaveUp = true   // a drag that isn't moving a window (selection, resize, scroll bar…)
                }
                return
            }
        }
        update(shift: Self.shiftHeld(e))
    }

    private func flagsChanged(_ e: NSEvent) {
        if window != nil { update(shift: Self.shiftHeld(e)) }
    }

    /// The event's flags, or the live keyboard state (covers ⇧ pressed between events).
    private static func shiftHeld(_ e: NSEvent) -> Bool {
        e.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.shift)
    }

    /// The frontmost window under a point, from the window server: normal and floating windows,
    /// below the Dock and menu bar, skipping invisible ones.
    private static func windowUnder(_ p: NSPoint) -> (id: CGWindowID, pid: pid_t, bounds: CGRect)? {
        let cg = WindowMover.flip(CGRect(origin: p, size: .zero)).origin
        let me = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for w in list {
            guard let layer = w[kCGWindowLayer as String] as? Int, (0..<20).contains(layer),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            guard let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: d), bounds.contains(cg) else { continue }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return (id, pid, bounds)   // front to back: the first hit is the window that was clicked
        }
        return nil
    }

    private static func serverBounds(_ id: CGWindowID) -> CGRect? {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
              let dict = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dict)
    }

    private func update(shift: Bool) {
        guard shift, enabled else {
            overlay.hide()
            target = nil
            hit = nil
            return
        }
        let p = NSEvent.mouseLocation
        guard let screen = WindowMover.screen(containing: p) else { return }
        if screen != zoneScreen {
            zoneScreen = screen
            zones = ZoneStore.zones(for: screen)
        }
        // If zones overlap, the smallest one under the mouse wins.
        let newHit = zones.indices.filter { zones[$0].contains(p) }
            .min { zones[$0].width * zones[$0].height < zones[$1].width * zones[$1].height }
        if newHit != hit || target == nil {
            hit = newHit
            // A display with a single zone fills edge to edge unless the user turned that off.
            let noGaps = zones.count == 1 && UserDefaults.standard.bool(forKey: "singleZoneNoGaps")
            target = newHit.map { noGaps ? zones[$0] : ZoneStore.padded(zones[$0], in: screen) }
            log.info("shift-drag: \(self.zones.count) zones, hovering \(newHit.map { "zone \($0 + 1)" } ?? "none", privacy: .public)")
        }
        overlay.show(on: screen, zones: zones, highlighted: hit)
    }

    private func mouseUp() {
        if let window, let target {
            let original = startFrame
            // Let the system finish its own drag first, then place the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                WindowActions.shared.snap(window, to: target, original: original)
            }
        }
        overlay.hide()
        reset()
    }

    private func reset() {
        downPoint = nil
        candidate = nil
        gaveUp = false
        checks = 0
        window = nil
        startFrame = nil
        target = nil
        zoneScreen = nil
        zones = []
        hit = nil
    }
}
