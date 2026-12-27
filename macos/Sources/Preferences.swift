// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit
import SwiftUI
import UserNotifications

/// UserDefaults keys (domain: local.claude-session-monitor.menubar).
enum PrefKey {
    static let minWorkingSeconds = "minWorkingSeconds"           // Int, default 10
    static let notifyOnlyWhenUnfocused = "notifyOnlyWhenUnfocused" // Bool, default true
    static let playSound = "playSound"                           // Bool, default true
    static let muteNotifications = "muteNotifications"           // Bool, default false
    static let menuBarIcon = "menuBarIcon"                       // String (MenuBarIcon), default "code"
    static let showAllSessions = "showAllSessions"               // Bool, default true
    static let maxSessions = "maxSessions"                       // Int 1...999, default 10 (used when !showAllSessions)
    static let showActivity = "showActivity"                     // Bool, default true: animation + label in the menu bar
    static let showActivityTime = "showActivityTime"             // Bool, default true: elapsed clock after the label
    static let activityAnimation = "activityAnimation"           // String (ActivityAnimation), default "robot"
    static let activityColor = "activityColor"                   // String (ActivityColor), default "system"
    static let activityCustomColor = "activityCustomColor"       // String "#RRGGBB", used when activityColor == "custom"
    static let showBadges = "showBadges"                         // Bool, default true: colored waiting/finished counts
    static let waitingBadgeColor = "waitingBadgeColor"           // String (ActivityColor.badgeChoices), default "orange"
    static let finishedBadgeColor = "finishedBadgeColor"         // String (ActivityColor.badgeChoices), default "blue"
    static let showRemoteSessions = "showRemoteSessions"         // Bool, default true: Remote Control sessions on other computers
    static let hooksDeclined = "hooksDeclined"                   // Bool: said "Not Now" / disconnected; don't ask at launch

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            minWorkingSeconds: 10,
            notifyOnlyWhenUnfocused: true,
            playSound: true,
            muteNotifications: false,
            menuBarIcon: MenuBarIcon.code.rawValue,
            showAllSessions: true,
            maxSessions: 10,
            showActivity: true,
            showActivityTime: true,
            activityAnimation: ActivityAnimation.robot.rawValue,
            activityColor: ActivityColor.system.rawValue,
            activityCustomColor: "#D97757",
            showBadges: true,
            waitingBadgeColor: ActivityColor.orange.rawValue,
            finishedBadgeColor: ActivityColor.blue.rawValue,
            showRemoteSessions: true,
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
    @AppStorage(PrefKey.showAllSessions) private var showAllSessions = true
    @AppStorage(PrefKey.maxSessions) private var maxSessions = 10
    @AppStorage(PrefKey.showActivity) private var showActivity = true
    @AppStorage(PrefKey.showActivityTime) private var showActivityTime = true
    @AppStorage(PrefKey.activityAnimation) private var activityAnimation = ActivityAnimation.robot.rawValue
    @AppStorage(PrefKey.activityColor) private var activityColor = ActivityColor.system.rawValue
    @AppStorage(PrefKey.activityCustomColor) private var activityCustomColor = "#D97757"
    @AppStorage(PrefKey.showBadges) private var showBadges = true
    @AppStorage(PrefKey.waitingBadgeColor) private var waitingBadgeColor = ActivityColor.orange.rawValue
    @AppStorage(PrefKey.finishedBadgeColor) private var finishedBadgeColor = ActivityColor.blue.rawValue
    @AppStorage(PrefKey.showRemoteSessions) private var showRemoteSessions = true
    @ObservedObject private var connection = HookConnection.shared
    @State private var openAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var permission: UNAuthorizationStatus?

    let dataDirectory: URL
    let sendTest: () -> Void

    var body: some View {
        Form {
            Section("Claude Code") {
                LabeledContent {
                    switch connection.status {
                    case .connected:
                        Button("Disconnect") { connection.disconnect() }
                    case .notConnected, .outdated:
                        Button("Connect") { connection.connect() }
                    case .unreadable:
                        Button("Try Again") { connection.refresh() }
                    }
                } label: {
                    switch connection.status {
                    case .connected:
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .notConnected:
                        Label("Not connected", systemImage: "circle.dashed")
                    case .outdated:
                        Label("Needs updating", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
                    case .unreadable:
                        Label("Can't read the settings", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Text("Hooks in \(HookInstaller.settingsURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) tell the app what your sessions do. Other settings stay as they are; a backup is saved before each change.")
                }
                if case .unreadable(let message) = connection.status {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                if let error = connection.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Toggle(isOn: $showRemoteSessions) {
                    Text("Show Remote Control sessions")
                    Text("Sessions on your other computers, from the list the Claude app saves on this Mac. They update only while the Claude app is open.")
                }
                Toggle("Open at login", isOn: Binding(
                    get: { openAtLogin },
                    set: { on in
                        do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                        openAtLogin = LoginItem.isEnabled
                    }
                ))
                if LoginItem.needsApproval {
                    Text("Allow it in System Settings › General › Login Items.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let loginError {
                    Text(loginError).font(.footnote).foregroundStyle(.red)
                }
            }
            Section("Appearance") {
                Toggle("Show all sessions in the menu", isOn: $showAllSessions)
                if !showAllSessions {
                    LabeledContent {
                        HStack(spacing: 4) {
                            TextField("Sessions", value: $maxSessions, format: .number)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 56)
                            Stepper("Sessions", value: $maxSessions, in: 1...Self.maxSessionsLimit)
                                .labelsHidden()
                        }
                    } label: {
                        Text("Sessions shown")
                        Text("Waiting and working first, then the most recent idle ones")
                    }
                    .onAppear { maxSessions = Self.clampSessions(maxSessions) }
                    .onChange(of: maxSessions) { value in
                        let clamped = Self.clampSessions(value)
                        if clamped != value { maxSessions = clamped }
                    }
                }
                Toggle(isOn: $showActivity) {
                    Text("Show activity in the menu bar")
                    Text("While a session works: an animation and what it is doing")
                }
                Picker(selection: $activityAnimation) {
                    ForEach(ActivityAnimation.allCases) { style in
                        Text(style.label).tag(style.rawValue)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("Animation")
                        ActivityPreview(style: ActivityAnimation(rawValue: activityAnimation) ?? .robot,
                                        color: ActivityColor(rawValue: activityColor) ?? .system,
                                        customHex: activityCustomColor)
                    }
                }
                .disabled(!showActivity)
                Picker("Animation color", selection: $activityColor) {
                    ForEach(ActivityColor.allCases) { c in
                        Text(c.label).tag(c.rawValue)
                    }
                }
                .disabled(!showActivity)
                if activityColor == ActivityColor.custom.rawValue {
                    ColorPicker("Custom color", selection: Binding(
                        get: { Color(nsColor: NSColor(hex: activityCustomColor) ?? .systemOrange) },
                        set: { activityCustomColor = NSColor($0).hexString }
                    ), supportsOpacity: false)
                    .disabled(!showActivity)
                }
                Toggle("Show how long the turn has run", isOn: $showActivityTime)
                    .disabled(!showActivity)
                Toggle(isOn: $showBadges) {
                    Text("Show counts in the menu bar")
                    Text("Sessions waiting for you, and sessions that finished since you last looked")
                }
                Picker("Waiting color", selection: $waitingBadgeColor) {
                    ForEach(ActivityColor.badgeChoices) { c in
                        Text(c.label).tag(c.rawValue)
                    }
                }
                Picker("Finished color", selection: $finishedBadgeColor) {
                    ForEach(ActivityColor.badgeChoices) { c in
                        Text(c.label).tag(c.rawValue)
                    }
                }
                .disabled(!showBadges)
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
        .onAppear {
            refreshPermission()
            connection.refresh()
            openAtLogin = LoginItem.isEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermission()
        }
        // The grouped form scrolls, so the window need not hold every row (see PreferencesWindowController).
        .frame(width: PreferencesWindowController.width)
        .frame(minHeight: PreferencesWindowController.minHeight)
    }
}

/// The chosen menu bar animation, playing at its real speed.
private struct ActivityPreview: View {
    let style: ActivityAnimation
    let color: ActivityColor
    let customHex: String   // only here so the preview redraws when the custom color changes

    var body: some View {
        let frames = color.frames(for: style)
        TimelineView(.periodic(from: .now, by: style.frameInterval)) { context in
            let i = Int(context.date.timeIntervalSinceReferenceDate / style.frameInterval)
            if color == .system {
                Image(nsImage: frames[i % frames.count])
                    .renderingMode(.template)
                    .foregroundStyle(.primary)
            } else {
                Image(nsImage: frames[i % frames.count])
            }
        }
        .frame(width: 20, height: 18)
        .accessibilityHidden(true)
    }
}

final class PreferencesWindowController {
    static let width: CGFloat = 460
    static let minHeight: CGFloat = 360
    private static let preferredHeight: CGFloat = 640

    /// 640 pt, or less when a screen is too short for it: the shortest screen's usable height
    /// (menu bar and Dock excluded) minus room for the title bar, never under 360 pt.
    static func defaultHeight() -> CGFloat {
        guard let shortest = NSScreen.screens.map(\.visibleFrame.height).min() else { return preferredHeight }
        return max(minHeight, min(preferredHeight, shortest - 80))
    }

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
            host.sizingOptions = [] // the window sets its own height; the form scrolls inside it
            let w = NSWindow(contentViewController: host)
            w.title = "Claude Session Monitor Preferences"
            w.styleMask = [.titled, .closable, .resizable]
            w.isReleasedWhenClosed = false
            // Only the height can change: a fixed-width column of settings.
            w.contentMinSize = NSSize(width: Self.width, height: Self.minHeight)
            w.contentMaxSize = NSSize(width: Self.width, height: .greatestFiniteMagnitude)
            w.setContentSize(NSSize(width: Self.width, height: Self.defaultHeight()))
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
    static let maxSessionsLimit = 999

    static func clampSessions(_ value: Int) -> Int { min(max(value, 1), maxSessionsLimit) }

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
