import DailyCore
import Foundation
import UserNotifications

/// Posts the Sentinel's digest as one macOS notification, only at a digest moment (never per finding). Titles come
/// from detectors; nothing the model wrote is shown in the notification. Does nothing outside a bundled app, where
/// the notification center is unavailable.
@MainActor
enum SentinelNotifier {
    static func post(_ findings: [SentinelFinding]) {
        guard !findings.isEmpty, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = findings.count == 1 ? "1 thing needs you" : "\(findings.count) things need you"
        content.body = findings.prefix(3).map(\.candidate.title).joined(separator: "\n")
        content.threadIdentifier = "sentinel"
        let request = UNNotificationRequest(identifier: "sentinel-digest", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            center.add(request)
        }
    }
}
