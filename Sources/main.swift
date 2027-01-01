import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var monitor: HotkeyMonitor!
    private var retryTimer: Timer?
    private let dragSnapper = DragSnapper()

    func applicationDidFinishLaunching(_ note: Notification) {
        guard AppMover.ensureInApplications() else { return }

        monitor = HotkeyMonitor()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = AppIcon.menuBarImage()
        statusItem.button?.setAccessibilityLabel("Snapgrid")
        statusItem.button?.toolTip = "Snapgrid"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Ask for Accessibility on first launch.
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        WindowMover.configureAccessibilityTimeout()
        WindowMover.observeScreenChanges()
        startMonitor()
        dragSnapper.start()

        // Launch at login is on by default: register once on first run; the menu toggle can turn it off.
        if !UserDefaults.standard.bool(forKey: "didSetupLoginItem.Snapgrid") {
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "didSetupLoginItem.Snapgrid")
            } catch {
                NSLog("Snapgrid: couldn't register login item: \(error.localizedDescription)")
            }
        }
    }

    private func startMonitor() {
        if monitor.start() { retryTimer?.invalidate(); retryTimer = nil; return }
        // Accessibility not granted yet: keep trying until the user flips the switch.
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startMonitor() }
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let header = NSMenuItem(title: "Snapgrid \(version)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let status = NSMenuItem(title: monitor.isRunning ? "Snapgrid is active" : "Waiting for Accessibility permission…",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let wm = NSMenuItem(title: "Window management", action: nil, keyEquivalent: "")
        wm.isEnabled = false
        menu.addItem(wm)
        menu.addItem(item("Edit Zones…", #selector(editZones), on: false))
        menu.addItem(item("Snap to zones: hold ⇧ while dragging a window", #selector(toggleZoneSnapping),
                          on: UserDefaults.standard.bool(forKey: "zoneSnapping")))
        let inner = Int(ZoneStore.innerGap), outer = Int(ZoneStore.outerGap)
        let gapsItem = NSMenuItem(title: "Window gaps: \(inner) pt between · \(outer) pt edges", action: nil, keyEquivalent: "")
        let gapsMenu = NSMenu()
        var matchedPreset = false
        for preset in ZoneStore.gapPresets {
            let on = inner == Int(preset.value) && outer == Int(preset.value)
            matchedPreset = matchedPreset || on
            let label = preset.value == 0 ? preset.name : "\(preset.name) (\(Int(preset.value)) pt)"
            let i = item(label, #selector(setGapPreset(_:)), on: on)
            i.tag = Int(preset.value)
            gapsMenu.addItem(i)
        }
        gapsMenu.addItem(.separator())
        gapsMenu.addItem(item("Custom…", #selector(customGaps), on: !matchedPreset))
        gapsItem.submenu = gapsMenu
        menu.addItem(gapsItem)
        menu.addItem(item("No gaps on displays with a single zone", #selector(toggleSingleZoneNoGaps),
                          on: UserDefaults.standard.bool(forKey: "singleZoneNoGaps")))
        // A checkmark shows whether the shortcuts are on; the window has the switch and the key list.
        menu.addItem(item("Keyboard Shortcuts…", #selector(openShortcuts), on: ShortcutStore.isEnabled))
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.knollsoft.Rectangle").isEmpty,
           ShortcutStore.isEnabled {
            let warn = NSMenuItem(title: "⚠︎ Rectangle is also running and may use the same shortcuts", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        menu.addItem(.separator())

        let login = item("Launch at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        if SMAppService.mainApp.status == .requiresApproval {
            login.title = "Launch at login (needs approval in System Settings…)"
            login.state = .mixed
        }
        menu.addItem(login)
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item("Grant Accessibility…", #selector(openAX), on: false))
        }
        if !AXIsProcessTrusted() {
            let hint = NSMenuItem(title: "Drag Snapgrid from the Finder window into the list, then switch it on", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(item("Restart Snapgrid (after granting permissions)", #selector(restart), on: false))
        menu.addItem(item("Quit Snapgrid", #selector(quit), on: false, key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, on: Bool, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc private func editZones() { ZoneEditor.shared.open() }
    @objc private func toggleZoneSnapping() {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "zoneSnapping"), forKey: "zoneSnapping")
    }
    @objc private func toggleSingleZoneNoGaps() {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: "singleZoneNoGaps"), forKey: "singleZoneNoGaps")
    }
    @objc private func setGapPreset(_ sender: NSMenuItem) {
        UserDefaults.standard.set(Double(sender.tag), forKey: "gapInner")
        UserDefaults.standard.set(Double(sender.tag), forKey: "gapOuter")
    }

    /// Small dialog with the two gap values (0–200 pt).
    @objc private func customGaps() {
        func field(_ value: CGFloat) -> NSTextField {
            let f = NSTextField(string: String(Int(value)))
            let fmt = NumberFormatter()
            fmt.allowsFloats = false
            fmt.minimum = 0
            fmt.maximum = 200
            f.formatter = fmt
            f.alignment = .right
            f.widthAnchor.constraint(equalToConstant: 60).isActive = true
            return f
        }
        func row(_ label: String, _ f: NSTextField) -> NSStackView {
            let l = NSTextField(labelWithString: label)
            l.widthAnchor.constraint(equalToConstant: 160).isActive = true
            f.setAccessibilityTitleUIElement(l)   // VoiceOver reads "Between windows: 8" instead of "text field"
            return NSStackView(views: [l, f, NSTextField(labelWithString: "pt")])
        }
        let innerField = field(ZoneStore.innerGap), outerField = field(ZoneStore.outerGap)
        let stack = NSStackView(views: [row("Between windows:", innerField), row("At screen edges:", outerField)])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: 56)

        let alert = NSAlert()
        alert.messageText = "Window gaps"
        alert.informativeText = "Used when snapping to zones and by the keyboard shortcuts."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = innerField
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        func clamp(_ f: NSTextField) -> Double { min(max(Double(f.integerValue), 0), 200) }
        UserDefaults.standard.set(clamp(innerField), forKey: "gapInner")
        UserDefaults.standard.set(clamp(outerField), forKey: "gapOuter")
    }
    @objc private func openShortcuts() { ShortcutsWindowController.shared.show() }
    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        // macOS can hold a registered login item until the user allows it in Login Items.
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("Snapgrid: login item change failed: \(error.localizedDescription)")
            NSApp.activate()
            let a = NSAlert()
            a.messageText = "Couldn't change Launch at Login"
            a.informativeText = "You can turn Snapgrid on or off in System Settings → General → Login Items."
            a.addButton(withTitle: "Open Login Items")
            a.addButton(withTitle: "OK")
            if a.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
    }
    @objc private func openAX() { openPrivacyPane("Privacy_Accessibility") }
    /// Opens a Privacy & Security page and, next to it, a Finder window with this app selected,
    /// so it can be dragged straight into the list (macOS won't always list a self-signed app on its own).
    private func openPrivacyPane(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }
    @objc private func restart() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

// Build-time helper: `Snapgrid --render-icon <dir>` writes the PNGs for AppIcon.iconset.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon" {
    let dir = URL(fileURLWithPath: CommandLine.arguments[2])
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try? AppIcon.renderAppIcon(px: base * scale)?.write(to: dir.appendingPathComponent(name))
        }
    }
    exit(0)
}

// Maintenance helper: `Snapgrid --unregister-login-item` removes this app's login item and exits.
if CommandLine.arguments.contains("--unregister-login-item") {
    do { try SMAppService.mainApp.unregister(); print("login item removed") }
    catch { print("unregister failed: \(error.localizedDescription)") }
    exit(0)
}

// Only one copy runs at a time (e.g. login item firing while one is already open). A copy opened from
// elsewhere (a new version on a disk image) carries on, so AppMover can offer to replace the running one.
if MainActor.assumeIsolated({ AppMover.isInstalled }), let me = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: me)
       .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    exit(0)
}

UserDefaults.standard.register(defaults: ["zoneSnapping": true, "rectangleShortcuts": true,
                                          "gapInner": 8.0, "gapOuter": 8.0,
                                          "singleZoneNoGaps": true])

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
