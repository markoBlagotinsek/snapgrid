import AppKit

/// Global keyboard hook (needs Accessibility permission). Maps Rectangle-style ⌃⌥ chords to window
/// actions and swallows them so the focused app never sees them; every other key passes through.
@MainActor
final class HotkeyMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = 1 << CGEventType.keyDown.rawValue
        let ref = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: tapCallback, userInfo: ref)
        else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Rectangle-style window shortcuts (⌃⌥ + arrows, U/I/J/K, D/F/G/E/T, ↩, C, ⌫, -/=, ⌃⌥⌘ ←/→).
        if type == .keyDown, UserDefaults.standard.bool(forKey: "rectangleShortcuts"),
           let action = RectangleShortcuts.action(key: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags) {
            WindowActions.shared.perform(action)
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return MainActor.assumeIsolated { monitor.handle(type, event) }
}
