// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Darwin
import Foundation

/// `ClaudeSessionMonitor --hook`: the Claude Code hook handler, run by Claude Code for every
/// hook event (SessionStart, UserPromptSubmit, Stop, StopFailure, Notification, PreToolUse, PostToolUse,
/// SessionEnd). Reads the hook JSON from stdin and keeps one record per session in
/// `SessionStore.defaultDirectory/<session_id>.json`, which the menu bar app watches.
///
/// Rules: be fast, never block, never print to stdout (UserPromptSubmit stdout is added to
/// Claude's context) or stderr, never fail loudly — always exit 0. Unknown record fields are
/// kept. Logs to ~/.cache/claude-session-monitor/csm-hook.log when that file exists (create it
/// to turn logging on, delete it to turn it off) or CSM_DEBUG is set.
enum HookHandler {
    static func run() -> Never {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] {
            handle(payload, directory: SessionStore.defaultDirectory)
        }
        exit(0)
    }

    static func handle(_ p: [String: Any], directory: URL) {
        let event = p["hook_event_name"] as? String ?? ""
        let sid = p["session_id"] as? String ?? ""
        // session ids are UUIDs; refuse anything that could escape the data dir
        guard !sid.isEmpty, sid.count <= 128,
              sid.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" })
        else { log("bad session id '\(sid)'"); return }

        let file = directory.appendingPathComponent(sid + ".json")
        let cwd = p["cwd"] as? String ?? ""
        let now = isoNow()
        let ntype = p["notification_type"] as? String ?? ""
        let nmsg = oneLine(p["message"] as? String ?? "")
        log("\(event) sid=\(sid) ntype=\(ntype)")

        let existing = read(file)
        var r = existing ?? newRecord(sid: sid, cwd: cwd, now: now)
        if let ep = ProcessInfo.processInfo.environment["CLAUDE_CODE_ENTRYPOINT"], !ep.isEmpty {
            r["entrypoint"] = ep
        }

        func setState(_ state: String, message: String = "") {
            if r["state"] as? String != state {
                r["state"] = state
                r["state_since"] = now
            }
            r["message"] = message
        }

        switch event {
        case "SessionStart":
            if existing != nil { // resume / compact: refresh pid + cwd, keep state
                r["pid"] = Int(findClaudePid())
                r["cwd"] = cwd
            }
        case "UserPromptSubmit":
            r["state"] = "working"
            r["state_since"] = now
            r["turn_started_at"] = now
            // Claude Code also submits messages of its own as prompts, e.g. a background task's
            // `<task-notification>…`: keep the user's last prompt instead of showing that markup.
            let prompt = p["prompt"] as? String ?? ""
            if !isInjected(prompt) { r["last_prompt"] = shortPrompt(prompt) }
            r["message"] = ""
            r["tool"] = ""
        case "Stop":
            setState("idle")
            r["tool"] = ""
        case "StopFailure":
            // Sent instead of Stop when an API error (usage limit, auth, server error…) ended
            // the turn. A subagent's failure (agent_id set) doesn't end the session's turn.
            if let agent = p["agent_id"] as? String, !agent.isEmpty { return }
            setState("idle")
            r["tool"] = ""
        case "Notification":
            // "idle_prompt" is Claude nudging after ~60 s at the prompt; the session is already
            // idle, so don't turn every idle session "waiting". "auth_success" only reports a
            // login. Neither asks for input.
            if ntype == "idle_prompt" || ntype == "auth_success"
                || (ntype.isEmpty && nmsg.contains("waiting for your input")) { return }
            setState("waiting", message: nmsg)
        case "PreToolUse", "PostToolUse":
            // PreToolUse records the running tool, PostToolUse clears it. Either way a tool is
            // moving, so a pending permission prompt was answered: waiting -> working. No record
            // yet (installed mid-turn, cache cleared): we know it's working. Idle stays idle.
            if existing == nil || r["state"] as? String == "waiting" {
                r["state"] = "working"
                r["state_since"] = now
                r["message"] = ""
            }
            let tool = event == "PreToolUse" ? p["tool_name"] as? String ?? "" : ""
            r["tool"] = r["state"] as? String == "working" ? tool : ""
        case "SessionEnd":
            try? FileManager.default.removeItem(at: file)
            return
        default:
            return
        }
        write(r, to: file, directory: directory, sid: sid)
    }

    // MARK: - Record

    private static func newRecord(sid: String, cwd: String, now: String) -> [String: Any] {
        [
            "session_id": sid, "cwd": cwd, "pid": Int(findClaudePid()), "started_at": now,
            "state": "idle", "state_since": now, "turn_started_at": NSNull(), "last_prompt": "",
            "message": "", "tool": "", "entrypoint": "",
            "term_program": ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? "",
        ]
    }

    private static func read(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Write to a temp file in the same directory, then rename over the record.
    private static func write(_ record: [String: Any], to file: URL, directory: URL, sid: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        let tmp = directory.appendingPathComponent(".\(sid).\(getpid()).\(UInt32.random(in: 0...UInt32.max))")
        do {
            try data.write(to: tmp)
            guard rename(tmp.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? fm.removeItem(at: tmp)
            log("write failed: \(error)")
        }
    }

    // MARK: - Text

    private static func isoNow() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: #"[\n\r\x{1f}]"#, with: " ", options: .regularExpression)
    }

    /// A prompt Claude Code wrote itself rather than the user: it opens with a kebab-case tag
    /// such as `<task-notification>`. (The desktop app's own wrappers are snake_case.)
    static func isInjected(_ prompt: String) -> Bool {
        prompt.range(of: #"^\s*<[a-z]+(-[a-z]+)+[\s>]"#, options: .regularExpression) != nil
    }

    /// Whitespace collapsed, at most 80 characters.
    static func shortPrompt(_ prompt: String) -> String {
        var s = prompt.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if s.hasPrefix(" ") { s.removeFirst() }
        return s.count > 80 ? String(s.prefix(79)) + "…" : s
    }

    // MARK: - Finding the Claude process

    /// Walk up from our parent to the Claude Code process: its pid is what the app checks
    /// for liveness. Falls back to the direct parent.
    static func findClaudePid() -> pid_t {
        var pid = getppid()
        for _ in 0..<20 where pid > 1 {
            guard let info = processInfo(pid) else { break }
            if isClaude(path: info.path, pid: pid) { return pid }
            pid = info.ppid
        }
        return getppid()
    }

    private static func isClaude(path: String, pid: pid_t) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name == "claude" || name == "claude.exe" { return true }
        if path.contains("/claude/versions/") { return true }   // native installer: …/versions/<version>
        if name == "node" || name == "bun" {
            let args = arguments(pid)
            return args.contains("claude-code") || args.hasSuffix("/claude") || args.contains("/claude ")
        }
        return false
    }

    private static func processInfo(_ pid: pid_t) -> (ppid: pid_t, path: String)? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { return nil }
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))   // PROC_PIDPATHINFO_MAXSIZE
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return (pid_t(bsd.pbi_ppid), n > 0 ? String(cString: buf) : "")
    }

    /// The process's argv joined by spaces (KERN_PROCARGS2: argc, exec path, padding, argv…).
    private static func arguments(_ pid: pid_t) -> String {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
        let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        var parts = buf[MemoryLayout<Int32>.size..<size].split(separator: 0, omittingEmptySubsequences: true)
        guard !parts.isEmpty else { return "" }
        parts.removeFirst()   // exec path
        return parts.prefix(Int(argc)).map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
    }

    // MARK: - Debug log

    private static func log(_ message: @autoclosure () -> String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/claude-session-monitor/csm-hook.log")
        guard ProcessInfo.processInfo.environment["CSM_DEBUG"] != nil
            || FileManager.default.fileExists(atPath: url.path) else { return }
        let line = "\(Date()) csm-hook[\(getpid())]: \(message())\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? line.write(to: url, atomically: false, encoding: .utf8)
        }
    }
}
