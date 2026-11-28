import Foundation
import Combine
import UserNotifications

// MARK: - Native macOS notifications (Notification Center banners)

/// Posts local UNUserNotification banners on agent status transitions.
/// Requires the .app to be (ad-hoc) code-signed — the OS
/// won't grant notification authorization to an unsigned bundle.
@MainActor
final class LocalNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "agentMonitor.nativeNotifyEnabled")
            if enabled { requestAuthorization() }
        }
    }

    override init() {
        self.enabled = UserDefaults.standard.bool(forKey: "agentMonitor.nativeNotifyEnabled")
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, err in
            Self.log("requestAuthorization granted=\(granted) err=\(err.map { "\($0)" } ?? "nil")")
        }
    }

    func notify(title: String, body: String) {
        guard enabled else { Self.log("notify skipped (toggle off): \(title)"); return }
        deliver(title: title, body: body, sound: false, tag: "event")
    }

    /// On-demand test from Settings — always fires (ignores the toggle) and logs
    /// the current notification settings so we can see exactly what macOS allows.
    func sendTest() {
        deliver(title: "Agent Monitor", body: "Test notification — if you see this, banners work.",
                sound: true, tag: "test")
    }

    private func deliver(title: String, body: String, sound: Bool, tag: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { s in
            Self.log("\(tag): auth=\(s.authorizationStatus.rawValue) alert=\(s.alertSetting.rawValue) center=\(s.notificationCenterSetting.rawValue) lock=\(s.lockScreenSetting.rawValue)")
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound { content.sound = .default }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(req) { err in
            Self.log("\(tag) add: \(err.map { "ERROR \($0)" } ?? "ok") — \(title)")
        }
    }

    nonisolated static func log(_ m: String) { DebugLog.write("native: \(m)") }

    // Show banners even when Agent Monitor is the frontmost app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }
}
