import Foundation
import UserNotifications

private final class BannerPresentationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

/// System banners in Notification Center, not modal alerts.
/// Posting is gated by policy changes in AppMain, so a dropping battery
/// percentage never produces a stream of notifications.
enum PowerNotification {
    private static let presentationDelegate = BannerPresentationDelegate()

    static func requestAuthorization() {
        UNUserNotificationCenter.current().delegate = presentationDelegate
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            AppLog.write("notification authorization granted=\(granted) error=\(error?.localizedDescription ?? "none")")
        }
    }

    static func post(
        title: String,
        subtitle: String? = nil,
        body: String,
        identifier: String = UUID().uuidString
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle, !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLog.write("notification post failed: \(error.localizedDescription)")
            }
        }
    }

    /// Only a real policy transition deserves a banner.
    static func shouldPost(previous: PowerFlowPolicy, next: PowerFlowPolicy, priority: PowerFlowPolicy.LowBatteryPriority) -> Bool {
        previous != next && priority == .bothLow
    }
}
