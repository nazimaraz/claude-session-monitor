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
    var transcriptPath: String?
    /// The session's Remote Control id while that is on, to not list it as a remote one too.
    var bridgeSessionId: String?
    var tasks: [String: TaskRecord]?

    // Not in the record: worked out by SessionStore from the running processes and the transcript.
    /// Background tasks that still run, oldest first.
    var background: [BackgroundTask] = []
    /// The user interrupted the turn: idle, but not "finished".
    var interrupted = false
    /// Set for a Remote Control session on another computer (RemoteSessions.swift): it has no
    /// record, process or folder here.
    var remote: RemoteSession?

    struct TaskRecord: Codable, Equatable {
        var kind: String?
        var label: String?
        var startedAt: String?

        enum CodingKeys: String, CodingKey {
            case kind, label
            case startedAt = "started_at"
        }
    }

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
        case transcriptPath = "transcript_path"
        case bridgeSessionId = "bridge_session_id"
        case tasks
    }

    var project: String {
        if let remote { return remote.title }
        let base = (cwd as NSString).lastPathComponent
        return base.isEmpty ? (cwd.isEmpty ? "(unknown)" : cwd) : base
    }

    var stateSinceDate: Date { ISODate.parse(stateSince) ?? Date() }
    var turnStartedDate: Date? { turnStartedAt.flatMap(ISODate.parse) }

    /// Where the session runs: the Claude desktop app, a terminal/editor or another computer.
    /// nil when the hook did not record it (records written by older hooks).
    var surface: SessionSurface? {
        if remote != nil { return .remote }
        switch entrypoint ?? "" {
        case "": return nil
        case "claude-desktop": return .app
        default: return .cli   // cli, vscode, cursor, sdk…: a terminal or editor
        }
    }

    /// Start of the current turn, for the elapsed clock (falls back to the state change).
    var turnOrStateDate: Date { turnStartedDate ?? stateSinceDate }

    /// The background tasks the hook recorded, running or not.
    var recordedTasks: [BackgroundTask] {
        (tasks ?? [:]).filter { TaskProcesses.isTaskId($0.key) }.map { id, task in
            BackgroundTask(id: id, kind: task.kind.flatMap(BackgroundTask.Kind.init) ?? .command,
                           label: task.label ?? "", started: task.startedAt.flatMap(ISODate.parse))
        }
    }

    /// An idle session that still runs background tasks.
    var isInBackground: Bool { state == .idle && !background.isEmpty }

    /// Menu bar text for such a session: "Background command", "3 background tasks".
    var backgroundActivity: String {
        background.count == 1 ? "Background \(background[0].kind.rawValue)" : "\(background.count) background tasks"
    }

    /// When the oldest running background task started (the state change if unknown).
    var backgroundSinceDate: Date { background.compactMap(\.started).min() ?? stateSinceDate }

    /// The session as shown when the user interrupted its turn at `date`: idle since then. The
    /// interruption must come 1 s or more after the turn started: the hook's time is whole
    /// seconds, and the marker of an earlier turn can still be last when the next prompt's hook runs.
    func withInterruption(at date: Date?) -> Session {
        guard state != .idle, let date, let turn = turnStartedDate,
              date.timeIntervalSince(turn) >= 1 else { return self }
        var shown = self
        shown.state = .idle
        shown.stateSince = ISODate.string(from: date)
        shown.tool = ""
        shown.message = ""
        shown.interrupted = true
        return shown
    }

    /// What the session is doing right now: "Running command", "Editing", "Thinking"…
    var activity: String {
        switch state {
        case .waiting: return "Waiting for you"
        case .idle: return "Idle"
        case .working: return remote == nil ? Self.label(forTool: tool ?? "") : "Working remotely"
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
        if let remote { return remote.needsInput ? "needs your input" : "" }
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
    case app = "APP", cli = "CLI", remote = "RC"

    var label: String {
        switch self {
        case .app: return "Claude app"
        case .cli: return "Terminal / editor"
        case .remote: return "Remote Control, on another computer"
        }
    }
}

enum ISODate {
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Claude Code's transcripts have milliseconds; our records don't.
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(_ s: String) -> Date? { formatter.date(from: s) ?? fractional.date(from: s) }

    /// Whole seconds, like the hook writes them.
    static func string(from date: Date) -> String {
        formatter.string(from: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)))
    }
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
