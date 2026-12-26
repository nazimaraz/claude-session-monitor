// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Darwin
import Foundation

/// Work a session runs in the background: a command, a monitor or a subagent.
struct BackgroundTask: Equatable {
    enum Kind: String {
        case command, monitor, agent
    }

    let id: String
    let kind: Kind
    let label: String
    /// nil when the hook didn't see it start.
    let started: Date?

    /// "Command", "Monitor" or "Agent".
    var kindName: String { kind.rawValue.capitalized }

    /// The description, or what kind of work it is when the hook recorded none.
    var text: String {
        if !label.isEmpty { return label }
        return kind == .agent ? "Subagent" : "Background command"
    }

    /// The session's running background tasks: subagents from the record (SubagentStart until
    /// SubagentStop), and the commands and monitors the hook saw go to the background whose
    /// process still runs (`live`). Oldest first.
    ///
    /// A live process the hook didn't record (started before the hook handled background tasks)
    /// is a foreground command while the session works, so it counts only while the session is
    /// idle, and not while a subagent runs (its foreground commands look the same).
    static func running(recorded: [BackgroundTask], live: Set<String>, idle: Bool) -> [BackgroundTask] {
        let known = Set(recorded.map(\.id))
        var tasks = recorded.filter { $0.kind == .agent || live.contains($0.id) }
        if idle, !recorded.contains(where: { $0.kind == .agent }) {
            tasks += live.subtracting(known).map { BackgroundTask(id: $0, kind: .command, label: "", started: nil) }
        }
        return tasks.sorted {
            let (a, b) = ($0.started ?? .distantFuture, $1.started ?? .distantFuture)
            return a != b ? a < b : $0.id < $1.id
        }
    }
}

/// Finds the commands and monitors of a session that still run. They end without a hook event,
/// but Claude Code runs each one (foreground ones too, so they can be moved to the background)
/// as a child process with stdout in `…/<session_id>/tasks/<task_id>.output`.
enum TaskProcesses {
    static func liveIds(claudePid: pid_t, sessionId: String) -> Set<String> {
        Set(children(of: claudePid).compactMap { stdoutPath(of: $0) }
            .compactMap { taskId(fromOutput: $0, sessionId: sessionId) })
    }

    /// The task a process writes for, or nil for any other path or another session.
    static func taskId(fromOutput path: String, sessionId: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count >= 3, parts[parts.count - 3] == sessionId, parts[parts.count - 2] == "tasks",
              let file = parts.last, file.hasSuffix(".output") else { return nil }
        let id = String(file.dropLast(".output".count))
        return isTaskId(id) ? id : nil
    }

    static func isTaskId(_ id: String) -> Bool {
        id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        guard pid > 1 else { return [] }
        // sizes are in bytes; leave room for children started between the two calls
        let needed = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), nil, 0)
        guard needed > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(needed) / MemoryLayout<pid_t>.size + 16)
        let filled = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &pids,
                                   Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
    }

    /// The file a process's stdout goes to; nil for a pipe, a socket or another user's process.
    private static func stdoutPath(of pid: pid_t) -> String? {
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, STDOUT_FILENO, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvip.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
