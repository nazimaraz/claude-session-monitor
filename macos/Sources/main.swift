// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

// Command-line modes, used by Claude Code, install.sh / uninstall.sh and the tests. They never
// start the menu bar app.
let arguments = CommandLine.arguments
if arguments.contains("--hook") {
    HookHandler.run()   // never returns; silent, always exits 0
}
if arguments.contains("--install-hooks") || arguments.contains("--uninstall-hooks") {
    let installing = arguments.contains("--install-hooks")
    do {
        let changed = try installing ? HookInstaller.install() : HookInstaller.uninstall()
        let path = HookInstaller.settingsURL.path
        print(changed ? (installing ? "hooks added to \(path)" : "hooks removed from \(path)")
                      : "\(path) already up to date")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
// For tests and debugging: what the app reads from the Claude app's saved session list.
if arguments.contains("--remote-sessions") {
    guard let list = ClaudeAppCache().read().flatMap(RemoteSessionList.init(pageData:)) else {
        FileHandle.standardError.write(Data("no session list found\n".utf8))
        exit(1)
    }
    let output: [String: Any] = [
        "fetched_at": ISODate.string(from: list.fetchedAt),
        "sessions": list.sessions.map {
            ["id": $0.id, "title": $0.title, "state": $0.state.rawValue, "needs_input": $0.needsInput,
             "unread": $0.unread, "updated_at": ISODate.string(from: $0.updatedAt), "model": $0.model] as [String: Any]
        },
    ]
    let json = try? JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: json ?? Data(), as: UTF8.self))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
