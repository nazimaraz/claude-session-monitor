// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit
import ServiceManagement

/// Where the app runs from. The Claude Code hooks point at this app's executable, so it must
/// live somewhere permanent before it connects: not inside the mounted disk image, and not
/// at the random read-only path macOS runs a freshly downloaded app from (App Translocation).
enum AppPlacement {
    static var bundleURL: URL { Bundle.main.bundleURL }

    static var isTemporary: Bool {
        let path = bundleURL.path
        return path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/")
    }

    /// Asks to copy the app into Applications, then opens the copy and quits (or just quits).
    static func offerMove() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move to Applications?"
        alert.informativeText = """
            Claude Session Monitor is running from \(bundleURL.path.hasPrefix("/Volumes/") ? "the disk image" : "a temporary location"). \
            Claude Code will run it for every session, so it needs a permanent place first.
            """
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return }

        do {
            let destination = try copyToApplications()
            csmLog("copied to \(destination.path); relaunching")
            // Open the copy only after this instance is gone: a second instance quits at once.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                                  "relaunch", String(getpid()), destination.path]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            showMoveError(error)
            NSApp.terminate(nil)
        }
    }

    /// /Applications if writable, else ~/Applications. Replaces an older copy of this app.
    private static func copyToApplications() throws -> URL {
        let fm = FileManager.default
        let name = bundleURL.lastPathComponent
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let user = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let folder = fm.isWritableFile(atPath: system.path) ? system : user
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) {
            // only ever replace our own app
            guard Bundle(url: destination)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
            }
            try fm.trashItem(at: destination, resultingItemURL: nil)
        }
        // ditto keeps the signature, permissions and extended attributes of the bundle
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = [bundleURL.path, destination.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return destination
    }

    private static func showMoveError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.informativeText = "Drag Claude Session Monitor into your Applications folder yourself, then open it from there."
        alert.runModal()
    }
}

/// "Open at login". The app registers itself as a login item (SMAppService); install.sh adds a
/// LaunchAgent instead, which counts as on too, and turning this off removes either.
enum LoginItem {
    static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Bundle.main.bundleIdentifier ?? "local.claude-session-monitor.menubar").plist")
    }

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    /// macOS wants the user to allow it in System Settings › General › Login Items.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ on: Bool) throws {
        if on {
            guard !isEnabled else { return }
            try SMAppService.mainApp.register()
        } else {
            if SMAppService.mainApp.status == .enabled || needsApproval { try SMAppService.mainApp.unregister() }
            try? FileManager.default.removeItem(at: launchAgentURL)
        }
    }
}
