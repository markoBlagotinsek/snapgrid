import AppKit

/// Global keyboard hook (needs Accessibility permission). Maps the window shortcuts (Shortcuts.swift) to window
/// actions and swallows them so the focused app never sees them; every other key passes through.
///
/// The tap runs on its own thread and only does a table lookup there. Moving windows talks to other
/// apps over Accessibility, which can stall on a busy app, so that work goes to the main thread
/// afterwards: a slow app can delay the window move, but never the keyboard.
@MainActor
final class HotkeyMonitor {
    private let context = TapContext()

    var isRunning: Bool { context.tap != nil }

    @discardableResult
    func start() -> Bool {
        guard context.tap == nil else { return true }
        ShortcutStore.publish()
        let mask = 1 << CGEventType.keyDown.rawValue
        let ref = Unmanaged.passUnretained(context).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: tapCallback, userInfo: ref)
        else { return false }
        context.tap = tap
        context.source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let context = self.context
        let thread = Thread { context.run() }
        thread.name = "Snapgrid key tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }
}

/// What the tap thread needs: the tap itself (to re-enable it) and nothing that belongs to the main thread.
private final class TapContext: @unchecked Sendable {
    var tap: CFMachPort?
    var source: CFRunLoopSource?

    /// Body of the tap thread: serve the tap until the app quits.
    func run() {
        guard let tap, let source else { return }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopRun()
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let refcon, let tap = Unmanaged<TapContext>.fromOpaque(refcon).takeUnretainedValue().tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }
    // Window shortcuts (defaults: ⌃⌥ + arrows, U/I/J/K, D/F/G/E/T, ↩, C, ⌫, -/=, ⌃⌥⌘ ←/→); user-editable.
    if type == .keyDown,
       let action = ShortcutTable.shared.action(key: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags) {
        // Holding the keys down repeats only the resize steps; a half would otherwise keep cycling its width.
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if !isRepeat || action == .larger || action == .smaller {
            DispatchQueue.main.async { MainActor.assumeIsolated { WindowActions.shared.perform(action) } }
        }
        return nil
    }
    return Unmanaged.passUnretained(event)
}
