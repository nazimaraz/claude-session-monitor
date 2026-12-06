// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit
import UserNotifications

/// Posts user notifications; clicking one opens that session (desktop app or its terminal).
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onClick: ((_ sessionId: String?, _ pid: pid_t?) -> Void)?
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func setUp() {
        center.delegate = self
        center.getNotificationSettings { [weak self] settings in
            csmLog("notification authorization status before request: \(Self.describe(settings.authorizationStatus))")
            self?.center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                if let error { csmLog("notification authorization error: \(error.localizedDescription)") }
                csmLog(granted ? "notifications permitted"
                               : "notifications not permitted; enable them in System Settings › Notifications")
            }
        }
    }

    static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        case .ephemeral: return "ephemeral"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    func tearDown() {
        center.delegate = nil
    }

    func post(title: String, body: String, sound: Bool, sessionId: String?, pid: pid_t?, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound { content.sound = .default }
        var info: [String: Any] = [:]
        if let sessionId { info["session_id"] = sessionId }
        if let pid { info["pid"] = Int(pid) }
        content.userInfo = info
        // one notification per session: a newer one replaces the older one
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        center.getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                self?.center.add(request) { error in
                    if let error {
                        csmLog("failed to post notification: \(error.localizedDescription)")
                        Self.postViaAppleScript(title: title, body: body, sound: sound)
                    }
                }
            default:
                // not (yet) allowed for this bundle: fall back so the user still gets told
                Self.postViaAppleScript(title: title, body: body, sound: sound)
            }
        }
    }

    /// Fallback when the app has no notification permission. Shows up as coming from
    /// Script Editor and clicking it doesn't focus the terminal.
    private static func postViaAppleScript(title: String, body: String, sound: Bool) {
        func quote(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var script = "display notification \(quote(body)) with title \(quote(title))"
        if sound { script += " sound name \"Glass\"" }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { csmLog("osascript fallback failed: \(error.localizedDescription)") }
    }

    // Show banners even though the (menu-bar) app may count as active.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let info = response.notification.request.content.userInfo
            let sessionId = info["session_id"] as? String
            let pid = (info["pid"] as? Int).map { pid_t($0) }
            DispatchQueue.main.async { self.onClick?(sessionId, pid) }
        }
        completionHandler()
    }
}
