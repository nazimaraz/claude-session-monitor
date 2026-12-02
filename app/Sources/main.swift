// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

// Command-line modes, used by Claude Code and by install.sh / uninstall.sh. They never start
// the menu bar app.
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
