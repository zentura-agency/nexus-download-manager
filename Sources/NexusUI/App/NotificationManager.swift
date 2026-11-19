import Foundation
import UserNotifications
import NexusCore

/// Posts user notifications for completed and failed transfers.
///
/// Authorization is requested lazily, the first time a notification would be shown while
/// `settings.general.showNotifications` is on. When the user denies permission notifications are
/// silently skipped. In processes without an app bundle (`swift run`, tests) every call is a no-op,
/// because `UNUserNotificationCenter` requires a bundle identifier.
@MainActor
final class NotificationManager {
    enum Kind: String, Sendable { case completed, failed }

    enum Authorization: Equatable, Sendable { case notDetermined, granted, denied }

    private(set) var authorization: Authorization = .notDetermined
    private var requestInFlight = false

    /// True only when running from an `.app` bundle with a bundle identifier.
    nonisolated static var isAvailable: Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        return Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Shows a notification if `enabled` and permitted. Never throws; failures are logged.
    func notify(_ kind: Kind, title: String, body: String, enabled: Bool) async {
        guard enabled, Self.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        if authorization == .notDetermined {
            guard !requestInFlight else { return }
            requestInFlight = true
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                authorization = granted ? .granted : .denied
            } catch {
                authorization = .denied
                NexusLog.ui.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
            }
            requestInFlight = false
        }
        guard authorization == .granted else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = kind.rawValue
        if kind == .completed { content.sound = .default }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await center.add(request)
        } catch {
            NexusLog.ui.error("Posting notification failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
