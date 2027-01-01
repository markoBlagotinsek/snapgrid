import AppKit

/// Keeps the app in /Applications. macOS ties Accessibility and Screen Recording permissions to
/// the copy that asked for them, so an app opened straight from a disk image or a build folder
/// would collect permissions that vanish with that copy. Run from anywhere else, the app offers to
/// move itself to /Applications, restarts from there and ejects the disk image it came from.
@MainActor
enum AppMover {
    private static var here: URL { Bundle.main.bundleURL.resolvingSymlinksInPath() }
    static var isInstalled: Bool { here.deletingLastPathComponent().path == "/Applications" }

    /// Returns true when the app may carry on starting up from where it is.
    static func ensureInApplications() -> Bool {
        if isInstalled { return true }
        let here = here

        let name = (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "This app"
        let dest = URL(fileURLWithPath: "/Applications").appendingPathComponent(here.lastPathComponent)

        NSApp.activate()
        let alert = NSAlert()
        if let old = Bundle(url: dest)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let new = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            alert.messageText = "Replace \(name) in Applications?"
            alert.informativeText = "Version \(old) is installed. It will quit and move to the Trash, and version \(new) will take its place. Your settings are kept."
            alert.addButton(withTitle: "Replace")
        } else {
            alert.messageText = "Move \(name) to Applications?"
            alert.informativeText = "\(name) needs to run from the Applications folder so macOS keeps its permissions. It will move itself there and restart."
            alert.addButton(withTitle: "Move to Applications")
        }
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return false
        }

        do {
            let fm = FileManager.default
            // Copy first, under a temporary name: if that fails, the installed version is untouched.
            let incoming = dest.deletingLastPathComponent().appendingPathComponent(".\(name)-\(UUID().uuidString).app")
            do { try fm.copyItem(at: here, to: incoming) } catch { try? fm.removeItem(at: incoming); throw error }
            quitOtherCopies()
            do {
                if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
                try fm.moveItem(at: incoming, to: dest)
            } catch { try? fm.removeItem(at: incoming); throw error }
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

    /// Quits every other running copy and waits for it: the new one exits at once if it still sees one.
    private static func quitOtherCopies() {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        func alive() -> [NSRunningApplication] { others.filter { kill($0.processIdentifier, 0) == 0 } }
        others.forEach { $0.terminate() }
        for _ in 0..<30 where !alive().isEmpty { usleep(100_000) }
        alive().forEach { $0.forceTerminate() }
        for _ in 0..<10 where !alive().isEmpty { usleep(100_000) }
    }

    private static func quoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
