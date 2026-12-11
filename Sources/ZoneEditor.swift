import AppKit

/// Full-screen zone editor, one window per display.
///   drag on empty space → new zone · drag a zone → move · drag a corner → resize
///   right-click or ⌫ → delete · ↩ saves · esc cancels · toolbar has presets
@MainActor
final class ZoneEditor {
    static let shared = ZoneEditor()
    private var windows: [EditorWindow] = []

    var isOpen: Bool { !windows.isEmpty }

    func open() {
        close()
        for screen in NSScreen.screens {
            let w = EditorWindow(screen: screen) { [weak self] save in self?.finish(save: save) }
            windows.append(w)
            w.orderFrontRegardless()
        }
        NSApp.activate()
        // Keyboard focus goes to the display under the mouse.
        let p = NSEvent.mouseLocation
        (windows.first { NSMouseInRect(p, $0.frame, false) } ?? windows.first)?.makeKey()
    }

    private func finish(save: Bool) {
        if save {
            for w in windows { ZoneStore.setZones(w.editor.screenZones, for: w.targetScreen) }
        }
        close()
    }

    private func close() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }
}

// MARK: - Window

@MainActor
private final class EditorWindow: NSWindow {
    let targetScreen: NSScreen
    let editor: EditorView

    init(screen: NSScreen, onFinish: @escaping (Bool) -> Void) {
        targetScreen = screen
        editor = EditorView(screen: screen, onFinish: onFinish)
        super.init(contentRect: WindowMover.usableFrame(screen), styleMask: [.borderless], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        contentView = editor
        setFrame(WindowMover.usableFrame(screen), display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Editing surface

@MainActor
private final class EditorView: NSView {
    private let screen: NSScreen
    private let onFinish: (Bool) -> Void
    private var zones: [CGRect]            // view coordinates
    private var selected: Int?

    private enum Drag {
        case create(start: NSPoint)
        case move(index: Int, grabOffset: NSPoint)
        case resize(index: Int, anchor: NSPoint)
    }
    private var drag: Drag?

    private let handle: CGFloat = 18
    private let snapDistance: CGFloat = 12
    private let minSize: CGFloat = 60

    /// Zones converted back to screen coordinates (for saving).
    var screenZones: [CGRect] {
        let o = WindowMover.usableFrame(screen).origin
        return zones.map { $0.offsetBy(dx: o.x, dy: o.y) }
    }

    init(screen: NSScreen, onFinish: @escaping (Bool) -> Void) {
        self.screen = screen
        self.onFinish = onFinish
        let o = WindowMover.usableFrame(screen).origin
        zones = ZoneStore.zones(for: screen).map { $0.offsetBy(dx: -o.x, dy: -o.y) }
        super.init(frame: NSRect(origin: .zero, size: WindowMover.usableFrame(screen).size))
        buildToolbar()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: toolbar

    private func buildToolbar() {
        let bar = NSVisualEffectView()
        bar.material = .hudWindow
        bar.state = .active
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 12
        bar.appearance = NSAppearance(named: .darkAqua)

        let title = NSTextField(labelWithString: "Zones · \(screen.localizedName)")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let hint = NSTextField(labelWithString: "Drag to draw · drag to move · drag a corner to resize · right-click to delete · ↩ save · esc cancel")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        var buttons: [NSView] = ZoneStore.Preset.allCases.map { preset in
            let b = NSButton(title: preset.rawValue, target: self, action: #selector(applyPreset(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(preset.rawValue)
            b.bezelStyle = .rounded
            Self.setIcon(b, LucideIcon.preset(preset))
            return b
        }
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearAll))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        let save = NSButton(title: "Save", target: self, action: #selector(save))
        Self.setIcon(clear, LucideIcon.eraser)
        Self.setIcon(cancel, LucideIcon.x)
        Self.setIcon(save, LucideIcon.check)
        save.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        buttons += [spacer(), clear, cancel, save]

        let row = NSStackView(views: buttons)
        row.spacing = 8
        let stack = NSStackView(views: [title, row, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            // Buttons span the full width (presets left, actions right), so the side padding
            // matches the 16 pt insets whichever line is widest.
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 24),
        ])
    }

    private static func setIcon(_ button: NSButton, _ svgBody: String) {
        button.image = LucideIcon.image(svgBody)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
    }

    /// Flexible gap between the presets and the actions (at least 12 pt).
    private func spacer() -> NSView {
        let v = NSView()
        v.widthAnchor.constraint(greaterThanOrEqualToConstant: 12).isActive = true
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    @objc private func applyPreset(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let preset = ZoneStore.Preset(rawValue: id) else { return }
        let o = WindowMover.usableFrame(screen).origin
        zones = preset.zones.map { ZoneStore.absolute($0, in: screen).offsetBy(dx: -o.x, dy: -o.y) }
        selected = nil
        needsDisplay = true
    }

    @objc private func clearAll() { zones.removeAll(); selected = nil; needsDisplay = true }
    @objc private func cancel() { onFinish(false) }
    @objc private func save() { onFinish(true) }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        for (i, z) in zones.enumerated() {
            ZoneStyle.draw(z, index: i, highlighted: false, selected: i == selected)
            drawSizeLabel(z)
            if i == selected { drawHandles(z) }
        }
        if zones.isEmpty {
            let s = NSAttributedString(string: "Drag anywhere to draw a zone, or pick a preset above", attributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.7)])
            s.draw(at: NSPoint(x: bounds.midX - s.size().width / 2, y: bounds.midY))
        }
    }

    private func drawSizeLabel(_ z: CGRect) {
        let s = NSAttributedString(string: "\(Int(z.width)) × \(Int(z.height))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.white.withAlphaComponent(0.7)])
        s.draw(at: NSPoint(x: z.minX + 14, y: z.minY + 12))
    }

    private func drawHandles(_ z: CGRect) {
        NSColor.white.setFill()
        for c in corners(of: z) {
            NSBezierPath(ovalIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)).fill()
        }
    }

    private func corners(of z: CGRect) -> [NSPoint] {
        [NSPoint(x: z.minX + 4, y: z.minY + 4), NSPoint(x: z.maxX - 4, y: z.minY + 4),
         NSPoint(x: z.minX + 4, y: z.maxY - 4), NSPoint(x: z.maxX - 4, y: z.maxY - 4)]
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let p = convert(event.locationInWindow, from: nil)
        // Corner handles first (on any zone), then zone bodies (topmost = last drawn), else draw new.
        for (i, z) in zones.enumerated().reversed() {
            if let c = corners(of: z).first(where: { hypot($0.x - p.x, $0.y - p.y) <= handle }) {
                let anchor = NSPoint(x: c.x < z.midX ? z.maxX : z.minX, y: c.y < z.midY ? z.maxY : z.minY)
                drag = .resize(index: i, anchor: anchor)
                selected = i
                needsDisplay = true
                return
            }
        }
        if let i = zones.indices.reversed().first(where: { zones[$0].contains(p) }) {
            drag = .move(index: i, grabOffset: NSPoint(x: p.x - zones[i].minX, y: p.y - zones[i].minY))
            selected = i
        } else {
            zones.append(CGRect(origin: snapped(p), size: .zero))
            selected = zones.count - 1
            drag = .create(start: snapped(p))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .create(let start):
            guard let i = selected else { return }
            zones[i] = rect(start, snapped(p, excluding: i))
        case .resize(let index, let anchor):
            zones[index] = rect(anchor, snapped(p, excluding: index))
        case .move(let index, let grab):
            var r = zones[index]
            r.origin = NSPoint(x: p.x - grab.x, y: p.y - grab.y)
            zones[index] = snappedMove(r, excluding: index)
        case nil:
            return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // Discard accidental tiny zones.
        if case .create = drag, let i = selected, zones[i].width < minSize || zones[i].height < minSize {
            zones.remove(at: i)
            selected = nil
        }
        drag = nil
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = zones.indices.reversed().first(where: { zones[$0].contains(p) }) {
            zones.remove(at: i)
            selected = nil
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: // ⌫ / ⌦
            if let i = selected { zones.remove(at: i); selected = nil; needsDisplay = true }
        case 53: onFinish(false)          // esc
        case 36, 76: onFinish(true)       // ↩
        default: super.keyDown(with: event)
        }
    }

    // MARK: geometry + edge snapping

    private func rect(_ a: NSPoint, _ b: NSPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersection(bounds)
    }

    /// Edges zones can snap to: the screen's edges, its middle, and other zones' edges.
    private func guides(excluding: Int?) -> (xs: [CGFloat], ys: [CGFloat]) {
        var xs: [CGFloat] = [0, bounds.width, bounds.midX], ys: [CGFloat] = [0, bounds.height, bounds.midY]
        for (i, z) in zones.enumerated() where i != excluding {
            xs += [z.minX, z.maxX]
            ys += [z.minY, z.maxY]
        }
        return (xs, ys)
    }

    private func snap(_ v: CGFloat, to candidates: [CGFloat]) -> CGFloat {
        guard let best = candidates.min(by: { abs($0 - v) < abs($1 - v) }), abs(best - v) <= snapDistance else { return v }
        return best
    }

    private func snapped(_ p: NSPoint, excluding: Int? = nil) -> NSPoint {
        let g = guides(excluding: excluding)
        return NSPoint(x: snap(p.x, to: g.xs), y: snap(p.y, to: g.ys))
    }

    private func snappedMove(_ r: CGRect, excluding: Int) -> CGRect {
        let g = guides(excluding: excluding)
        var out = r
        let left = snap(r.minX, to: g.xs), right = snap(r.maxX, to: g.xs)
        out.origin.x = left != r.minX ? left : (right != r.maxX ? right - r.width : r.minX)
        let bottom = snap(r.minY, to: g.ys), top = snap(r.maxY, to: g.ys)
        out.origin.y = bottom != r.minY ? bottom : (top != r.maxY ? top - r.height : r.minY)
        // Keep it on screen.
        out.origin.x = min(max(out.minX, 0), bounds.width - out.width)
        out.origin.y = min(max(out.minY, 0), bounds.height - out.height)
        return out
    }
}

// MARK: - Toolbar icons

/// Icons from Lucide (https://lucide.dev, ISC license), drawn from their SVG source.
/// "Priority" (¼ | ½ | ¼) has no Lucide icon, so it uses the same style with its own lines.
enum LucideIcon {
    static let frame = #"<rect width="18" height="18" x="3" y="3" rx="2"/>"#
    static let square = frame                                                        // square
    static let columns2 = frame + #"<path d="M12 3v18"/>"#                         // columns-2
    static let columns3 = frame + #"<path d="M9 3v18"/><path d="M15 3v18"/>"#      // columns-3
    static let grid2x2 = frame + #"<path d="M12 3v18"/><path d="M3 12h18"/>"#      // grid-2x2
    static let priority = frame + #"<path d="M7.5 3v18"/><path d="M16.5 3v18"/>"#  // custom
    static let eraser = #"<path d="M21 21H8a2 2 0 0 1-1.42-.587l-3.994-3.999a2 2 0 0 1 0-2.828l10-10a2 2 0 0 1 2.829 0l5.999 6a2 2 0 0 1 0 2.828L12.834 21"/><path d="m5.082 11.09 8.828 8.828"/>"#
    static let x = #"<path d="M18 6 6 18"/><path d="m6 6 12 12"/>"#
    static let check = #"<path d="M20 6 9 17l-5-5"/>"#

    static func preset(_ p: ZoneStore.Preset) -> String {
        switch p {
        case .single: return square
        case .twoColumns: return columns2
        case .threeColumns: return columns3
        case .grid: return grid2x2
        case .priority: return priority
        }
    }

    /// A 14 pt template image (tinted like the button's text) from an icon's SVG elements.
    static func image(_ body: String, size: CGFloat = 14) -> NSImage? {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" \
        stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">\(body)</svg>
        """
        guard let img = NSImage(data: Data(svg.utf8)) else { return nil }
        img.size = NSSize(width: size, height: size)
        img.isTemplate = true
        return img
    }
}
