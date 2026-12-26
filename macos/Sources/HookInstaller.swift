// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// Adds and removes our hook entries in Claude Code's settings.json. The hook command is
/// this app's own executable with `--hook`, so nothing else needs to be installed.
///
/// - Only our handlers are touched; other settings and hooks stay as they are.
/// - The file is backed up (`settings.json.csm-backup-<timestamp>`) before every change.
/// - A symlinked settings.json is written through to its target, keeping its permissions.
/// - Entries from earlier versions (the `csm-hook.sh` script) and entries pointing at an
///   older location of the app are replaced.
enum HookInstaller {
    static let events = ["SessionStart", "UserPromptSubmit", "Stop", "StopFailure", "Notification",
                         "PreToolUse", "PostToolUse", "SubagentStart", "SubagentStop", "SessionEnd"]

    enum Status: Equatable {
        case connected
        /// Our hooks are there, but for another app location, an older version or not every event.
        case outdated
        case notConnected
        case unreadable(String)
    }

    enum InstallError: LocalizedError {
        case notAnObject(String)
        var errorDescription: String? {
            switch self {
            case .notAnObject(let path): return "\(path) is not a JSON object; it was left unchanged."
            }
        }
    }

    static var settingsURL: URL {
        let dir: URL
        if let custom = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
        }
        return dir.appendingPathComponent("settings.json")
    }

    /// `"/…/Claude Session Monitor.app/Contents/MacOS/ClaudeSessionMonitor" --hook`
    static var command: String {
        let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
        return "\"\(exe)\" --hook"
    }

    /// Ours: the app's hook command (from any location) or the old shell script.
    static func isOurs(_ command: String) -> Bool {
        command.contains("/ClaudeSessionMonitor\" --hook")
            || command.contains("/ClaudeSessionMonitor --hook")
            || command.contains("claude-session-monitor/csm-hook.sh")
    }

    // MARK: - Status

    static func status() -> Status {
        let settings: [String: Any]
        do {
            guard let s = try load() else { return .notConnected }
            settings = s
        } catch {
            return .unreadable(error.localizedDescription)
        }
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        var anyOurs = false, allCurrent = true
        for event in events {
            let commands = ourCommands(in: hooks[event])
            anyOurs = anyOurs || !commands.isEmpty
            if commands != [command] { allCurrent = false }
        }
        // a stray handler of ours under an event we no longer use
        for (event, value) in hooks where !events.contains(event) && !ourCommands(in: value).isEmpty {
            anyOurs = true
            allCurrent = false
        }
        if allCurrent { return .connected }
        return anyOurs ? .outdated : .notConnected
    }

    // MARK: - Install / uninstall

    /// Makes every event run exactly one handler of ours, the current command.
    /// Returns false if the file already was that way.
    @discardableResult
    static func install() throws -> Bool {
        try modify { hooks in
            removeOurs(from: &hooks)
            for event in events {
                var groups = hooks[event] as? [Any] ?? []
                groups.append(["matcher": "", "hooks": [["type": "command", "command": command, "timeout": 5]]])
                hooks[event] = groups
            }
        }
    }

    /// Removes every handler of ours. Returns false if there was none.
    @discardableResult
    static func uninstall() throws -> Bool {
        try modify { hooks in removeOurs(from: &hooks) }
    }

    // MARK: - Internals

    private static func ourCommands(in value: Any?) -> [String] {
        (value as? [Any] ?? []).flatMap { group -> [String] in
            ((group as? [String: Any])?["hooks"] as? [Any] ?? []).compactMap { handler in
                guard let cmd = (handler as? [String: Any])?["command"] as? String, isOurs(cmd) else { return nil }
                return cmd
            }
        }
    }

    /// Drops our handlers, then any group or event they leave empty.
    private static func removeOurs(from hooks: inout [String: Any]) {
        for (event, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            var kept: [Any] = []
            for group in groups {
                guard var g = group as? [String: Any], let handlers = g["hooks"] as? [Any] else {
                    kept.append(group); continue
                }
                let others = handlers.filter { h in
                    guard let cmd = (h as? [String: Any])?["command"] as? String else { return true }
                    return !isOurs(cmd)
                }
                if others.count == handlers.count { kept.append(group); continue }
                if !others.isEmpty { g["hooks"] = others; kept.append(g) }
            }
            if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
        }
    }

    /// nil when the file doesn't exist.
    private static func load() throws -> [String: Any]? {
        let url = settingsURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.notAnObject(url.path)
        }
        return object
    }

    private static func modify(_ change: (inout [String: Any]) -> Void) throws -> Bool {
        var settings = try load() ?? [:]
        let before = settings["hooks"] as? [String: Any] ?? [:]
        var hooks = before
        change(&hooks)
        if NSDictionary(dictionary: hooks).isEqual(to: before) { return false }
        if hooks.isEmpty { settings.removeValue(forKey: "hooks") } else { settings["hooks"] = hooks }
        try save(settings)
        return true
    }

    private static func save(_ settings: [String: Any]) throws {
        let fm = FileManager.default
        let url = settingsURL
        let target = url.resolvingSymlinksInPath()   // keep a symlinked dotfile intact
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        var permissions: Any? = nil
        if fm.fileExists(atPath: target.path) {
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("settings.json.csm-backup-\(stamp.string(from: Date()))")
            if !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: target, to: backup) }
            permissions = try fm.attributesOfItem(atPath: target.path)[.posixPermissions]
        }

        var data = try JSONSerialization.data(withJSONObject: settings,
                                              options: [.prettyPrinted, .withoutEscapingSlashes])
        data.append(0x0A)
        let tmp = target.deletingLastPathComponent()
            .appendingPathComponent(".settings.json.csm-\(getpid())")
        try data.write(to: tmp)
        if let permissions { try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: tmp.path) }
        guard rename(tmp.path, target.path) == 0 else {
            try? fm.removeItem(at: tmp)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path])
        }
    }
}

/// The app's view of the hook connection, shared by the menu, Preferences and first launch.
final class HookConnection: ObservableObject {
    static let shared = HookConnection()

    @Published private(set) var status: HookInstaller.Status = .notConnected
    @Published private(set) var lastError: String?
    /// Called on the main queue after every status change (the menu rebuilds its banner).
    var onChange: (() -> Void)?

    var isConnected: Bool { status == .connected }

    func refresh() {
        let new = HookInstaller.status()
        guard new != status else { return }
        status = new
        onChange?()
    }

    /// Adds (or repairs) the hooks. Returns false and sets `lastError` on failure.
    @discardableResult
    func connect() -> Bool {
        do {
            if try HookInstaller.install() { csmLog("hooks installed in \(HookInstaller.settingsURL.path)") }
            lastError = nil
            UserDefaults.standard.set(false, forKey: PrefKey.hooksDeclined)
        } catch {
            lastError = error.localizedDescription
            csmLog("hook install failed: \(error)")
        }
        refresh()
        return lastError == nil
    }

    func disconnect() {
        do {
            if try HookInstaller.uninstall() { csmLog("hooks removed from \(HookInstaller.settingsURL.path)") }
            lastError = nil
            // the user chose this: don't ask again at the next launch
            UserDefaults.standard.set(true, forKey: PrefKey.hooksDeclined)
        } catch {
            lastError = error.localizedDescription
            csmLog("hook removal failed: \(error)")
        }
        refresh()
    }

    /// At launch: repair our hooks if they're out of date (they were added before, so that's
    /// already agreed to); offer to add them if they're missing and the user hasn't said no.
    func setUpAtLaunch() {
        refresh()
        switch status {
        case .connected, .unreadable:
            break
        case .outdated:
            connect()
        case .notConnected:
            if !UserDefaults.standard.bool(forKey: PrefKey.hooksDeclined) { askToConnect() }
        }
    }

    /// Explains what connecting does and asks first: it edits the user's Claude settings.
    func askToConnect() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Connect to Claude Code?"
        alert.informativeText = """
            To see your sessions, Claude Session Monitor adds a few hooks to \
            \(HookInstaller.settingsURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")). \
            Your other settings and hooks stay as they are, and a backup is saved next to the file.

            You can disconnect any time in Preferences.
            """
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Not Now")
        // first run of a downloaded app: nothing starts it at login yet
        var loginBox: NSButton?
        if !LoginItem.isEnabled {
            let box = NSButton(checkboxWithTitle: "Open Claude Session Monitor at login", target: nil, action: nil)
            box.state = .on
            alert.accessoryView = box
            loginBox = box
        }
        if alert.runModal() == .alertFirstButtonReturn {
            if !connect() { showError() }
            if loginBox?.state == .on {
                do { try LoginItem.set(true) } catch { csmLog("login item: \(error)") }
            }
        } else {
            UserDefaults.standard.set(true, forKey: PrefKey.hooksDeclined)
        }
    }

    func showError() {
        guard let lastError else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't update Claude Code's settings"
        alert.informativeText = lastError
        alert.runModal()
    }
}
