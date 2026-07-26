import Foundation
import UserNotifications
import AppKit

/// Thin wrapper around `UNUserNotificationCenter` for user-facing notifications.
///
/// Provides authorization requesting plus two convenience notifications:
/// one for a completed transcription (with a Reveal-in-Finder action) and
/// one for reporting errors.
enum Notifications {

    /// Identifier for the notification category that carries the reveal action.
    private static let completedCategoryID = "MEETING_COMPLETED"
    /// Identifier for the reveal-in-Finder action.
    private static let revealActionID = "REVEAL_IN_FINDER"

    /// Shared delegate instance kept alive for the process lifetime.
    private static let delegate = NotificationDelegate()

    /// Requests notification authorization (alerts + sound) and registers
    /// the notification categories/actions. Safe to call at launch.
    static func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate

        let revealAction = UNNotificationAction(
            identifier: revealActionID,
            title: "Reveal in Finder",
            options: [.foreground]
        )
        let completedCategory = UNNotificationCategory(
            identifier: completedCategoryID,
            actions: [revealAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([completedCategory])

        center.requestAuthorization(options: [.alert, .sound]) { _, _ in
            // Result intentionally ignored; failures degrade gracefully.
        }
    }

    /// Posts a "transcription completed" notification including a
    /// Reveal-in-Finder action that opens the saved transcript folder.
    /// - Parameters:
    ///   - title: The notification title (e.g. the meeting name).
    ///   - folder: The folder URL where the transcript was saved.
    static func notifyCompleted(title: String, folder: URL) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "Transcript saved to \(folder.lastPathComponent)"
        content.sound = .default
        content.categoryIdentifier = completedCategoryID
        content.userInfo = ["folderPath": folder.path]

        deliver(content)
    }

    /// Posts an error notification with the supplied message.
    /// - Parameter message: A human-readable description of the failure.
    static func notifyError(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "MeetingRecorder Error"
        content.body = message
        content.sound = .default

        deliver(content)
    }

    /// Delivers a notification immediately with a unique identifier.
    private static func deliver(_ content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

/// Handles notification presentation while the app is foregrounded and
/// responds to the Reveal-in-Finder action.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {

    /// Present notifications even when the app is in the foreground.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// Handle taps and action buttons; reveal the saved folder in Finder.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if let path = info["folderPath"] as? String, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        completionHandler()
    }
}
