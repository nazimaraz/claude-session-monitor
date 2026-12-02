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
/// written by csm-hook.sh.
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
    var termProgram: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case cwd, pid
        case startedAt = "started_at"
        case state
        case stateSince = "state_since"
        case turnStartedAt = "turn_started_at"
        case lastPrompt = "last_prompt"
        case message
        case termProgram = "term_program"
    }

    var project: String {
        let base = (cwd as NSString).lastPathComponent
        return base.isEmpty ? (cwd.isEmpty ? "(unknown)" : cwd) : base
    }

    var stateSinceDate: Date { ISODate.parse(stateSince) ?? Date() }
    var turnStartedDate: Date? { turnStartedAt.flatMap(ISODate.parse) }

    /// Subtitle line: the permission/input message while waiting, else the last prompt.
    var subtitle: String {
        if state == .waiting, let m = message, !m.isEmpty { return m }
        return lastPrompt ?? ""
    }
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
