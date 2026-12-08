import AppKit
import ReviewPingCore
import UserNotifications

/// Mac notifications for changes on your PRs. Clicking one opens the PR.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private var center: UNUserNotificationCenter { .current() }

    /// Asks macOS once for permission. Later calls do nothing new.
    func setUp() {
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ change: PRChange) {
        let content = UNMutableNotificationContent()
        content.title = change.title
        content.body = change.body
        content.sound = .default
        content.userInfo = ["url": change.pr.url]
        // One notification per PR and kind, so a repeat replaces the old one.
        let id = "\(change.pr.url)#\(String(describing: change.kind).prefix(while: { $0 != "(" }))"
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let link = response.notification.request.content.userInfo["url"] as? String,
              let url = URL(string: link)
        else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }

    /// Shows the banner even while the dropdown is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
