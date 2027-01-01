import AppKit
import Carbon.HIToolbox

// MARK: - Model

/// A key plus modifiers, stored as the hardware key code and the ⌃⌥⇧⌘ part of CGEventFlags.
struct Shortcut: Hashable {
    let keyCode: Int64
    let mods: UInt64

    static let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    init(keyCode: Int64, flags: CGEventFlags) {
        self.keyCode = keyCode
        mods = flags.intersection(Self.relevant).rawValue
    }

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        var f: CGEventFlags = []
        if modifiers.contains(.control) { f.insert(.maskControl) }
        if modifiers.contains(.option) { f.insert(.maskAlternate) }
        if modifiers.contains(.shift) { f.insert(.maskShift) }
        if modifiers.contains(.command) { f.insert(.maskCommand) }
        self.init(keyCode: Int64(keyCode), flags: f)
    }

    /// "⌃⌥←", in the order macOS menus use (⌃⌥⇧⌘).
    var displayString: String {
        let f = CGEventFlags(rawValue: mods)
        var s = ""
        if f.contains(.maskControl) { s += "⌃" }
        if f.contains(.maskAlternate) { s += "⌥" }
        if f.contains(.maskShift) { s += "⇧" }
        if f.contains(.maskCommand) { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }
}

/// The shortcut for each window action: built-in defaults, overridden by the user's choices.
@MainActor
enum ShortcutStore {
    static let didChange = Notification.Name("SnapgridShortcutsDidChange")
    /// The on/off switch for all shortcuts. (Key name kept from earlier versions so the setting carries over.)
    static let enabledKey = "rectangleShortcuts"
    private static let overridesKey = "shortcuts"

    /// True while the shortcuts window is recording a key, so the event tap lets keys through.
    static var isRecording = false { didSet { publish() } }

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            publish()
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    // Key codes: ← 123, → 124, ↓ 125, ↑ 126, ↩ 36, ⌫ 51, - 27, = 24,
    // U 32, I 34, J 38, K 40, D 2, F 3, G 5, E 14, T 17, C 8
    static let defaults: [WindowAction: Shortcut] = {
        let co: CGEventFlags = [.maskControl, .maskAlternate]
        let cos: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]
        let coc: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        func s(_ k: Int64, _ f: CGEventFlags) -> Shortcut { Shortcut(keyCode: k, flags: f) }
        return [
            .leftHalf: s(123, co), .rightHalf: s(124, co), .topHalf: s(126, co), .bottomHalf: s(125, co),
            .topLeft: s(32, co), .topRight: s(34, co), .bottomLeft: s(38, co), .bottomRight: s(40, co),
            .firstThird: s(2, co), .centerThird: s(3, co), .lastThird: s(5, co),
            .firstTwoThirds: s(14, co), .lastTwoThirds: s(17, co),
            .maximize: s(36, co), .maximizeHeight: s(126, cos), .center: s(8, co),
            .larger: s(24, co), .smaller: s(27, co), .restore: s(51, co),
            .nextDisplay: s(124, coc), .previousDisplay: s(123, coc),
        ]
    }()

    /// Saved as { action: [keyCode, mods] }; an empty array means "no shortcut".
    private static var overrides: [String: [Int64]] {
        (UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: [Int64]]) ?? [:]
    }

    static func shortcut(for action: WindowAction) -> Shortcut? {
        if let o = overrides[action.rawValue] {
            return o.count == 2 ? Shortcut(keyCode: o[0], flags: CGEventFlags(rawValue: UInt64(o[1]))) : nil
        }
        return defaults[action]
    }

    /// Sets (or clears, with nil) an action's shortcut. A shortcut can belong to one action only:
    /// returns the action it was taken from, if any.
    @discardableResult
    static func set(_ shortcut: Shortcut?, for action: WindowAction) -> WindowAction? {
        var o = overrides
        var previousOwner: WindowAction?
        if let shortcut {
            for other in WindowAction.allCases where other != action && self.shortcut(for: other) == shortcut {
                o[other.rawValue] = []
                previousOwner = other
            }
        }
        o[action.rawValue] = shortcut.map { [$0.keyCode, Int64($0.mods)] } ?? []
        // Drop entries that match the default, so later changes to the defaults still apply.
        for a in WindowAction.allCases {
            guard let v = o[a.rawValue] else { continue }
            let d = defaults[a].map { [$0.keyCode, Int64($0.mods)] } ?? []
            if v == d { o.removeValue(forKey: a.rawValue) }
        }
        UserDefaults.standard.set(o, forKey: overridesKey)
        publish()
        NotificationCenter.default.post(name: didChange, object: nil)
        return previousOwner
    }

    static func restoreDefaults() {
        UserDefaults.standard.removeObject(forKey: overridesKey)
        publish()
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static var isCustomized: Bool { !overrides.isEmpty }

    /// Rebuilds the table the event tap reads. Call after any change to shortcuts or the switches.
    static func publish() {
        var l: [Shortcut: WindowAction] = [:]
        for a in WindowAction.allCases { if let s = shortcut(for: a) { l[s] = a } }
        ShortcutTable.shared.update(enabled: isEnabled, recording: isRecording, lookup: l)
    }

    /// The action bound to a key event, if shortcuts are on.
    static func action(key: Int64, flags: CGEventFlags) -> WindowAction? {
        ShortcutTable.shared.action(key: key, flags: flags)
    }
}

/// A thread-safe copy of the shortcuts for the event tap, which runs on its own thread so a slow
/// or hung app can never hold up typing. The main thread publishes; the tap only reads.
final class ShortcutTable: @unchecked Sendable {
    static let shared = ShortcutTable()
    private let lock = NSLock()
    private var enabled = false, recording = false
    private var lookup: [Shortcut: WindowAction] = [:]

    func update(enabled: Bool, recording: Bool, lookup: [Shortcut: WindowAction]) {
        lock.lock(); defer { lock.unlock() }
        self.enabled = enabled
        self.recording = recording
        self.lookup = lookup
    }

    func action(key: Int64, flags: CGEventFlags) -> WindowAction? {
        lock.lock(); defer { lock.unlock() }
        guard enabled, !recording else { return nil }
        return lookup[Shortcut(keyCode: key, flags: flags)]
    }
}

// MARK: - Key names

enum KeyNames {
    private static let special: [Int64: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 36: "↩", 76: "⌤", 51: "⌫", 117: "⌦", 48: "⇥", 49: "Space",
        53: "⎋", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 75: "Keypad /", 78: "Keypad −", 81: "Keypad =",
        82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4",
        87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
    ]

    /// The key's label in the current keyboard layout ("U", "=", "Ž"…), or a symbol for special keys.
    static func name(for keyCode: Int64) -> String {
        if let s = special[keyCode] { return s }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

// MARK: - Recorder control

/// A button that shows a shortcut; click it, then press the new keys. Esc cancels, ⌫ alone clears.
@MainActor
final class ShortcutRecorder: NSButton {
    let windowAction: WindowAction
    var onRecord: ((Shortcut?) -> Void)?
    private var recording = false { didSet { refresh(); ShortcutStore.isRecording = recording } }

    init(action: WindowAction) {
        windowAction = action
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(startRecording)
        font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        widthAnchor.constraint(equalToConstant: 130).isActive = true
        setAccessibilityLabel("\(action.title) shortcut")
        setAccessibilityHelp("Press to record a new shortcut. Escape cancels, Delete clears it.")
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        if recording {
            title = "Type shortcut…"
            contentTintColor = .controlAccentColor
        } else {
            title = ShortcutStore.shortcut(for: windowAction)?.displayString ?? "None"
            contentTintColor = ShortcutStore.shortcut(for: windowAction) == nil ? .secondaryLabelColor : nil
        }
        setAccessibilityValue(recording ? "Recording" : title)
    }

    override var acceptsFirstResponder: Bool { true }

    @objc private func startRecording() {
        recording = true
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        if recording { recording = false }
        return super.resignFirstResponder()
    }

    // ⌘-chords arrive as key equivalents before keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        record(event)
    }

    private func record(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        switch (Int(event.keyCode), mods.isEmpty) {
        case (kVK_Escape, true):
            recording = false
        case (kVK_Delete, true), (kVK_ForwardDelete, true):
            recording = false
            onRecord?(nil)
        default:
            // A global shortcut needs ⌃, ⌥ or ⌘ (⇧ alone would hijack normal typing).
            guard !mods.intersection([.control, .option, .command]).isEmpty else { NSSound.beep(); return }
            recording = false
            onRecord?(Shortcut(keyCode: Int(event.keyCode), modifiers: mods))
        }
        window?.makeFirstResponder(nil)
    }
}

// MARK: - Window

@MainActor
final class ShortcutsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = ShortcutsWindowController()

    private var recorders: [ShortcutRecorder] = []
    private var clearButtons: [WindowAction: NSButton] = [:]
    private let enableBox = NSButton(checkboxWithTitle: "Use keyboard shortcuts", target: nil, action: nil)
    private let restoreButton = NSButton(title: "Restore Defaults", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: "")

    /// Two columns of sections, balanced so the window stays short enough for a laptop screen.
    private static let columns: [[(String, [WindowAction])]] = [
        [("Halves", [.leftHalf, .rightHalf, .topHalf, .bottomHalf]),
         ("Quarters", [.topLeft, .topRight, .bottomLeft, .bottomRight]),
         ("Displays", [.nextDisplay, .previousDisplay])],
        [("Thirds", [.firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds]),
         ("Size & Position", [.maximize, .maximizeHeight, .center, .larger, .smaller, .restore])],
    ]

    private init() {
        let w = ShortcutsWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Keyboard Shortcuts"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        buildContent()
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: ShortcutStore.didChange, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        reload()
        if window?.isVisible == false { window?.center() }
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Recording pauses every shortcut, so it must not outlive the window's focus.
    func windowDidResignKey(_ notification: Notification) { window?.makeFirstResponder(nil) }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)   // stops a recording in progress
        ShortcutStore.isRecording = false
    }

    private func buildContent() {
        enableBox.target = self
        enableBox.action = #selector(toggleEnabled)
        restoreButton.target = self
        restoreButton.action = #selector(restoreDefaults)
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let intro = NSTextField(wrappingLabelWithString: "Click a shortcut, then press the new keys. Esc cancels, Delete removes it. Halves cycle ½ → ⅔ → ⅓ when pressed again.")
        intro.textColor = .secondaryLabelColor
        intro.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let grids = Self.columns.map(makeGrid)
        let columnsRow = NSStackView(views: grids)
        columnsRow.orientation = .horizontal
        columnsRow.alignment = .top
        columnsRow.spacing = 32

        let bottom = NSStackView(views: [note, NSView(), restoreButton])
        bottom.distribution = .fill
        note.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [enableBox, intro, columnsRow, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(16, after: intro)
        stack.setCustomSpacing(20, after: columnsRow)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            intro.widthAnchor.constraint(equalTo: columnsRow.widthAnchor),
            bottom.widthAnchor.constraint(equalTo: columnsRow.widthAnchor),
        ])
        window?.contentView = content
        window?.setContentSize(content.fittingSize)
    }

    /// One column: a bold header per section, then "Label:  [shortcut]  (x)" rows.
    private func makeGrid(_ sections: [(String, [WindowAction])]) -> NSGridView {
        let grid = NSGridView(numberOfColumns: 3, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 8
        grid.yPlacement = .center
        grid.column(at: 0).xPlacement = .trailing
        for (i, (name, actions)) in sections.enumerated() {
            let header = NSTextField(labelWithString: name)
            header.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            let row = grid.addRow(with: [header, NSGridCell.emptyContentView, NSGridCell.emptyContentView])
            row.topPadding = i == 0 ? 0 : 10
            row.mergeCells(in: NSRange(location: 0, length: 3))
            row.cell(at: 0).xPlacement = .leading
            for action in actions {
                let label = NSTextField(labelWithString: action.title + ":")
                let rec = ShortcutRecorder(action: action)
                rec.onRecord = { [weak self] s in self?.assign(s, to: action) }
                recorders.append(rec)
                let icon = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove \(action.title) shortcut") ?? NSImage()
                let clear = NSButton(image: icon, target: self, action: #selector(clearShortcut(_:)))
                clear.isBordered = false
                clear.contentTintColor = .tertiaryLabelColor
                clear.toolTip = "Remove shortcut"
                clear.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
                clearButtons[action] = clear
                grid.addRow(with: [label, rec, clear])
            }
        }
        return grid
    }

    @objc private func reload() {
        let on = ShortcutStore.isEnabled
        enableBox.state = on ? .on : .off
        for r in recorders {
            r.refresh()
            r.isEnabled = on
            clearButtons[r.windowAction]?.isHidden = ShortcutStore.shortcut(for: r.windowAction) == nil
            clearButtons[r.windowAction]?.isEnabled = on
        }
        restoreButton.isEnabled = ShortcutStore.isCustomized
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.knollsoft.Rectangle").isEmpty, on {
            note.stringValue = "Rectangle is also running and may use the same shortcuts."
        } else if note.stringValue.hasPrefix("Rectangle") {
            note.stringValue = ""
        }
    }

    private func assign(_ s: Shortcut?, to action: WindowAction) {
        let taken = ShortcutStore.set(s, for: action)
        if let s, let taken {
            note.stringValue = "\(s.displayString) was moved from \(taken.title)."
        } else {
            note.stringValue = ""
        }
    }

    @objc private func toggleEnabled() {
        window?.makeFirstResponder(nil)   // stops a recording in progress
        ShortcutStore.isEnabled = enableBox.state == .on
    }

    @objc private func clearShortcut(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let action = WindowAction(rawValue: id) else { return }
        assign(nil, to: action)
    }

    @objc private func restoreDefaults() {
        ShortcutStore.restoreDefaults()
        note.stringValue = ""
    }
}

/// Esc and ⌘W close the window (the app has no menu bar of its own to provide them).
private final class ShortcutsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
