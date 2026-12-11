import AppKit

/// Keeps the app in /Applications. macOS ties Accessibility and Screen Recording permissions to
/// the copy that asked for them, so an app opened straight from a disk image or a build folder
/// would collect permissions that vanish with that copy. Run from anywhere else, the app offers to
/// move itself to /Applications, restarts from there and ejects the disk image it came from.
@MainActor
enum AppMover {
    /// Returns true when the app may carry on starting up from where it is.
    static func ensureInApplications() -> Bool {
        let here = Bundle.main.bundleURL.resolvingSymlinksInPath()
        if here.deletingLastPathComponent().path == "/Applications" { return true }

        let name = (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "This app"
        let dest = URL(fileURLWithPath: "/Applications").appendingPathComponent(here.lastPathComponent)

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Move \(name) to Applications?"
        alert.informativeText = "\(name) needs to run from the Applications folder so macOS keeps its permissions. It will move itself there and restart."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return false
        }

        do {
            let fm = FileManager.default
            // Stop an installed copy that is running, then replace it.
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where other.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                other.terminate()
            }
            if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
            try fm.copyItem(at: here, to: dest)
        } catch {
            let fail = NSAlert()
            fail.messageText = "Couldn't move \(name) to Applications"
            fail.informativeText = "\(error.localizedDescription)\n\nDrag \(name) into the Applications folder yourself, then open it from there."
            fail.runModal()
            NSApp.terminate(nil)
            return false
        }

        // Restart from /Applications once this copy has quit (the new copy would otherwise see this
        // one running and exit), make macOS forget this copy, and eject the disk image if it was one.
        var script = "sleep 1; "
        script += "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u \(quoted(here.path)) 2>/dev/null; "
        script += "open \(quoted(dest.path)); "
        let parts = here.pathComponents
        if parts.count > 2, parts[1] == "Volumes" {
            script += "sleep 1; hdiutil detach \(quoted("/Volumes/" + parts[2])) -quiet 2>/dev/null"
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", script]
        try? relaunch.run()
        NSApp.terminate(nil)
        return false
    }

    private static func quoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
