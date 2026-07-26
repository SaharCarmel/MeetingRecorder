import AppKit

/// Process-level lifecycle that SwiftUI scenes can't express: restoring
/// unfinished transcriptions at launch, and warning before quitting while
/// transcriptions are still running.
///
/// The menu's Quit button calls `NSApplication.shared.terminate(nil)`, which
/// routes through `applicationShouldTerminate` below, so the warning covers
/// every quit path (menu, ⌘Q, Force Quit's polite variant) without the menu
/// knowing anything about jobs.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        TranscriptionCenter.shared.restorePending()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = TranscriptionCenter.shared.activeCount
        guard running > 0 else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = running == 1
            ? "1 transcription is still running."
            : "\(running) transcriptions are still running."
        alert.informativeText =
            "Quitting stops them. They'll pick up again the next time you open MeetingRecorder."
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        // An .accessory app isn't active, so the alert would otherwise open behind
        // whatever the user is looking at.
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}
