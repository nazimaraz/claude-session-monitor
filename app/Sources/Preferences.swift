// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit
import SwiftUI
import UserNotifications

/// UserDefaults keys (domain: local.claude-session-monitor.menubar). The macOS
/// counterpart of the GSettings schema org.gnome.shell.extensions.claude-session-monitor.
enum PrefKey {
    static let minWorkingSeconds = "minWorkingSeconds"           // Int, default 10
    static let notifyOnlyWhenUnfocused = "notifyOnlyWhenUnfocused" // Bool, default true
    static let playSound = "playSound"                           // Bool, default true
    static let muteNotifications = "muteNotifications"           // Bool, default false
    static let menuBarIcon = "menuBarIcon"                       // String (MenuBarIcon), default "code"
    static let maxSessions = "maxSessions"                       // Int, 0 = all, default 0

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            minWorkingSeconds: 10,
            notifyOnlyWhenUnfocused: true,
            playSound: true,
            muteNotifications: false,
            menuBarIcon: MenuBarIcon.code.rawValue,
            maxSessions: 0,
        ])
    }
}

/// Selectable menu bar icons (SF Symbols). The active variant is used while
/// sessions are working or waiting.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case code, sparkle, sparkles, textBubble, bubbles, brain, stack, wand, terminal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .code: return "Code"
        case .sparkle: return "Sparkle"
        case .sparkles: return "Sparkles"
        case .textBubble: return "Text bubble"
        case .bubbles: return "Chat bubbles"
        case .brain: return "Brain"
        case .stack: return "Stack"
        case .wand: return "Magic wand"
        case .terminal: return "Terminal"
        }
    }

    var idleSymbol: String {
        switch self {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .sparkle: return "sparkle"
        case .sparkles: return "sparkles"
        case .textBubble: return "text.bubble"
        case .bubbles: return "bubble.left.and.bubble.right"
        case .brain: return "brain"
        case .stack: return "square.stack.3d.up"
        case .wand: return "wand.and.sparkles"
        case .terminal: return "terminal"
        }
    }

    var activeSymbol: String {
        switch self {
        case .textBubble, .bubbles, .brain, .stack, .terminal: return idleSymbol + ".fill"
        case .code, .sparkle, .sparkles, .wand: return idleSymbol
        }
    }

    static var current: MenuBarIcon {
        MenuBarIcon(rawValue: UserDefaults.standard.string(forKey: PrefKey.menuBarIcon) ?? "") ?? .code
    }
}

struct PreferencesView: View {
    @AppStorage(PrefKey.minWorkingSeconds) private var minWorkingSeconds = 10
    @AppStorage(PrefKey.notifyOnlyWhenUnfocused) private var notifyOnlyWhenUnfocused = true
    @AppStorage(PrefKey.playSound) private var playSound = true
    @AppStorage(PrefKey.muteNotifications) private var muteNotifications = false
    @AppStorage(PrefKey.menuBarIcon) private var menuBarIcon = MenuBarIcon.code.rawValue
    @AppStorage(PrefKey.maxSessions) private var maxSessions = 0
    @State private var permission: UNAuthorizationStatus?

    let dataDirectory: URL
    let sendTest: () -> Void

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Sessions shown in the menu", selection: $maxSessions) {
                    Text("All").tag(0)
                    ForEach([3, 5, 10, 15, 20], id: \.self) { n in Text("Last \(n)").tag(n) }
                }
                Picker("Menu bar icon", selection: $menuBarIcon) {
                    ForEach(MenuBarIcon.allCases) { icon in
                        Label(icon.label, systemImage: icon.idleSymbol).tag(icon.rawValue)
                    }
                }
            }
            Section("Notifications") {
                if let permission, permission != .authorized, permission != .provisional {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Notifications are turned off for this app", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Turn on \"Allow notifications\" for Claude Session Monitor in System Settings. Until then a fallback is used that appears as Script Editor and can't open the session when clicked.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("Open Notification Settings…", action: Self.openNotificationSettings)
                    }
                }
                Toggle("Mute all notifications", isOn: $muteNotifications)
                Stepper(value: $minWorkingSeconds, in: 0...3600, step: 5) {
                    LabeledContent("Notify when finished after at least",
                                   value: DurationFormat.short(TimeInterval(minWorkingSeconds)))
                }
                .disabled(muteNotifications)
                Toggle("Only when the session's terminal is not focused", isOn: $notifyOnlyWhenUnfocused)
                    .disabled(muteNotifications)
                Toggle("Play sound", isOn: $playSound)
                    .disabled(muteNotifications)
                HStack {
                    Button("Send test notification", action: sendTest)
                    Spacer()
                    Button("Notification settings…", action: Self.openNotificationSettings)
                }
            }
            Section("Data") {
                LabeledContent("Sessions folder") {
                    Button(dataDirectory.path.replacingOccurrences(
                        of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")) {
                        NSWorkspace.shared.open(dataDirectory)
                    }
                    .buttonStyle(.link)
                }
            }
            Section {
                Text("Unofficial. Not affiliated with Anthropic.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermission()
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

final class PreferencesWindowController {
    private var window: NSWindow?
    private let dataDirectory: URL
    private let sendTest: () -> Void

    init(dataDirectory: URL, sendTest: @escaping () -> Void) {
        self.dataDirectory = dataDirectory
        self.sendTest = sendTest
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: PreferencesView(dataDirectory: dataDirectory, sendTest: sendTest))
            let w = NSWindow(contentViewController: host)
            w.title = "Claude Session Monitor Preferences"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }
}

extension PreferencesView {
    private func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { permission = settings.authorizationStatus }
        }
    }

    static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? "local.claude-session-monitor.menubar"
        let urls = ["x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)",
                    "x-apple.systempreferences:com.apple.Notifications-Settings.extension"]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}
