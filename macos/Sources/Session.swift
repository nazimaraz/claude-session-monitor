// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Foundation

enum SessionState: String, Codable {
    case working, waiting, idle

    /// waiting first, then working, then idle
    var sortRank: Int {
        switch self {
        case .waiting: return 0
        case .working: return 1
        case .idle: return 2
        }
    }
}

/// One record in ~/.cache/claude-session-monitor/sessions/<session_id>.json,
/// written by the hook (`ClaudeSessionMonitor --hook`, HookHandler.swift).
struct Session: Codable, Equatable {
    let sessionId: String
    var cwd: String
    var pid: Int32?
    var startedAt: String?
    var state: SessionState
    var stateSince: String
    var turnStartedAt: String?
    var lastPrompt: String?
    var message: String?
    var tool: String?
    var termProgram: String?
    var entrypoint: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case cwd, pid
        case startedAt = "started_at"
        case state
        case stateSince = "state_since"
        case turnStartedAt = "turn_started_at"
        case lastPrompt = "last_prompt"
        case message, tool
        case termProgram = "term_program"
        case entrypoint
    }

    var project: String {
        let base = (cwd as NSString).lastPathComponent
        return base.isEmpty ? (cwd.isEmpty ? "(unknown)" : cwd) : base
    }

    var stateSinceDate: Date { ISODate.parse(stateSince) ?? Date() }
    var turnStartedDate: Date? { turnStartedAt.flatMap(ISODate.parse) }

    /// Where the session runs: the Claude desktop app or a terminal/editor. nil when the hook
    /// did not record it (records written by older hooks).
    var surface: SessionSurface? {
        switch entrypoint ?? "" {
        case "": return nil
        case "claude-desktop": return .app
        default: return .cli   // cli, vscode, cursor, sdk…: a terminal or editor
        }
    }

    /// Start of the current turn, for the elapsed clock (falls back to the state change).
    var turnOrStateDate: Date { turnStartedDate ?? stateSinceDate }

    /// What the session is doing right now: "Running command", "Editing", "Thinking"…
    var activity: String {
        switch state {
        case .waiting: return "Waiting for you"
        case .idle: return "Idle"
        case .working: return Self.label(forTool: tool ?? "")
        }
    }

    static func label(forTool tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput": return "Running command"
        case "Edit", "MultiEdit", "NotebookEdit": return "Editing"
        case "Write": return "Writing"
        case "Read": return "Reading"
        case "Grep", "Glob", "LS": return "Searching"
        case "WebFetch": return "Fetching web"
        case "WebSearch": return "Searching web"
        case "Task", "Agent": return "Delegating"
        case "TodoWrite": return "Planning"
        default:
            // mcp__<server>__<tool> -> "Using <server>"
            if tool.hasPrefix("mcp__") {
                let server = tool.dropFirst(5).components(separatedBy: "__").first ?? ""
                if !server.isEmpty, server.count <= 24 { return "Using \(server)" }
            }
            return "Using tool"
        }
    }

    /// Subtitle line: the permission/input message while waiting, else the last prompt.
    var subtitle: String {
        if state == .waiting, let m = message, !m.isEmpty { return m }
        return Self.readable(lastPrompt ?? "")
    }

    /// The prompt without markup the desktop app wraps around pasted text and attachments
    /// (`<pasted_content id="…">`, `</pasted_content>`, …), with whitespace collapsed.
    static func readable(_ prompt: String) -> String {
        // records written before the hook skipped injected prompts
        if HookHandler.isInjected(prompt) { return "" }
        return prompt
            // only snake_case tags, so a prompt that mentions <div> keeps it; a tag cut off by the
            // hook's 80-character limit is removed too
            .replacingOccurrences(of: #"</?[a-z]+_[a-z_]+(\s[^>]*)?(>|$)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

enum SessionSurface: String {
    case app = "APP", cli = "CLI"
}

enum ISODate {
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? { formatter.date(from: s) }
}

enum DurationFormat {
    /// 12s · 6m 12s · 1h 05m
    static func short(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }
}

/// Logs to the unified log (Console.app, `log stream`) and, with CSM_DEBUG=1, to stderr.
func csmLog(_ message: @autoclosure () -> String) {
    let text = message()
    NSLog("csm: %@", text)
    if ProcessInfo.processInfo.environment["CSM_DEBUG"] != nil {
        FileHandle.standardError.write(Data("csm: \(text)\n".utf8))
    }
}
