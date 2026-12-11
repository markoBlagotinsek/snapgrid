import AppKit
import ApplicationServices

/// Reads and moves other apps' windows through the Accessibility API.
///
/// Two coordinate systems meet here: Accessibility/CoreGraphics (origin at the top-left of the
/// primary display, y grows down) and Cocoa/NSScreen (origin bottom-left, y grows up).
/// Every frame this file takes or returns is in Cocoa coordinates.
@MainActor
enum WindowMover {
    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between the two systems (the conversion is its own inverse).
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// The focused window of the frontmost app.
    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &v) == .success,
              let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    /// The window under a point on screen.
    static func window(at p: NSPoint) -> AXUIElement? {
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(primaryHeight - p.y), &el) == .success,
              let el else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        if pid == ProcessInfo.processInfo.processIdentifier { return nil }
        if stringAttr(el, kAXRoleAttribute) == (kAXWindowRole as String) { return el }
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &w) == .success,
              let w, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }

    static func frame(of w: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return flip(CGRect(origin: origin, size: size))
    }

    /// Moves and resizes a window. Returns the frame the app actually accepted
    /// (apps with minimum sizes or character-cell grids may adjust it).
    @discardableResult
    static func setFrame(_ w: AXUIElement, _ frame: CGRect) -> CGRect? {
        let ax = flip(frame.integral)
        var pid: pid_t = 0
        AXUIElementGetPid(w, &pid)

        // Apps with "enhanced UI" (used by VoiceOver) animate every move; switch it off meanwhile.
        let app = AXUIElementCreateApplication(pid)
        let enhanced = boolAttr(app, "AXEnhancedUserInterface")
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }

        var size = ax.size, origin = ax.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size), let posValue = AXValueCreate(.cgPoint, &origin) else { return nil }
        // Size → position → size: moving between displays of different sizes can clamp the first resize.
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, posValue)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sizeValue)
        return self.frame(of: w)
    }

    /// The screen showing most of `frame`.
    static func screen(for frame: CGRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            area(a.frame.intersection(frame)) < area(b.frame.intersection(frame))
        }
    }

    static func screen(containing p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    /// The area windows can really use on a display. Like `visibleFrame` (no Dock), but also
    /// minus the menu bar when macOS shows one there without reporting it — which happens on
    /// secondary displays when "Displays have separate Spaces" is off.
    static func usableFrame(_ screen: NSScreen) -> CGRect {
        let key = NSStringFromRect(screen.frame)
        if let c = usableCache[key], Date().timeIntervalSince(c.time) < 3 { return c.rect }
        var v = screen.visibleFrame
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == menuLevel
            && (w[kCGWindowOwnerName as String] as? String) == "Window Server" {
            guard let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let axBounds = CGRect(dictionaryRepresentation: d) else { continue }
            let bar = flip(axBounds)
            guard bar.intersects(screen.frame), bar.width >= screen.frame.width * 0.5 else { continue }
            if bar.minY < v.maxY { v.size.height = max(0, bar.minY - v.minY) }
        }
        usableCache[key] = (v, Date())
        return v
    }
    private static var usableCache: [String: (rect: CGRect, time: Date)] = [:]

    // MARK: helpers

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    private static func boolAttr(_ el: AXUIElement, _ attr: String) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
        return (v as? Bool) ?? false
    }

    private static func stringAttr(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }
}

extension CGRect {
    /// Equal within a few points (apps often round sizes).
    func isClose(to other: CGRect, tolerance: CGFloat = 6) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
        abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
