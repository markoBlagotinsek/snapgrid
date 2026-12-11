import AppKit
import ApplicationServices

// Private API resolved at runtime so a missing symbol never crashes the app.
private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

enum WindowManager {
    private static let axGetWindow: AXGetWindowFn? = {
        let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
            ?? UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let p = dlsym(h, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(p, to: AXGetWindowFn.self)
    }()

    /// The CGWindowID behind an AX window element.
    static func windowID(_ el: AXUIElement) -> CGWindowID? {
        guard let fn = axGetWindow else { return nil }
        var id: CGWindowID = 0
        return fn(el, &id) == .success ? id : nil
    }
}
