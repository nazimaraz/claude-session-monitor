// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// Finding and focusing the terminal app that owns a Claude Code process.
///
/// BEST EFFORT. Walks the parent-process chain of the Claude pid until it hits a
/// regular GUI app (Terminal, iTerm2, Ghostty, VS Code, Claude desktop, ...) and
/// activates it.
///
/// TODO: focus the exact window/tab, not just the app. Possible approaches:
///   - Terminal.app / iTerm2: AppleScript, match the tab whose `tty` equals the
///     claude process's controlling tty (`ps -o tty= -p <pid>`); needs the
///     Automation permission.
///   - tmux / screen / ssh: the GUI ancestor is the tmux server's launcher or
///     nothing at all; would need `tmux select-window` via the client's tty.
enum TerminalFocus {
    static func parentPid(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let ppid = info.kp_eproc.e_ppid
        return ppid > 0 ? ppid : nil
    }

    /// The nearest ancestor of `pid` that is a regular (Dock) application.
    static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<32 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                return app
            }
            guard let parent = parentPid(of: current), parent > 1, parent != current else { return nil }
            current = parent
        }
        return nil
    }

    static func isOwnerFrontmost(pid: pid_t) -> Bool {
        guard let owner = owningApp(of: pid),
              let front = NSWorkspace.shared.frontmostApplication else { return false }
        return owner.processIdentifier == front.processIdentifier
    }

    /// Bring the terminal owning `pid` to the front. Returns false if none was found.
    @discardableResult
    static func focus(pid: pid_t) -> Bool {
        guard let app = owningApp(of: pid) else {
            csmLog("no GUI ancestor found for pid \(pid)")
            return false
        }
        if let url = app.bundleURL {
            // openApplication reliably activates a running app even from a menu-bar agent
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error {
                    csmLog("openApplication failed: \(error.localizedDescription)")
                    DispatchQueue.main.async { _ = app.activate(options: [.activateAllWindows]) }
                }
            }
            return true
        }
        return app.activate(options: [.activateAllWindows])
    }
}
