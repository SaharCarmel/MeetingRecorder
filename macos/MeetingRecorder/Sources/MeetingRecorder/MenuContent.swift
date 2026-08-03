import SwiftUI
import AppKit

/// The pull-down content shown by the `MenuBarExtra`.
///
/// Provides:
///  - A Start/Stop recording button whose label reflects the current
///    `RecordingState` (and shows elapsed time while recording). It is never
///    disabled — background transcriptions don't block a new recording.
///  - A row per in-flight or recently finished transcription.
///  - A Settings button that opens the Settings window.
///  - A Quit button that terminates the app.
struct MenuContent: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var center: TranscriptionCenter
    @EnvironmentObject var devices: AudioDevices

    /// SwiftUI's built-in action to open the `Settings` scene window
    /// (macOS 14+). This is far more reliable than the legacy
    /// `showSettingsWindow:` selector when invoked from a `MenuBarExtra`.
    @Environment(\.openSettings) private var openSettings

    /// Opens the "Meetings" `Window` scene by id.
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Primary action: start / stop. Always available.
        Button(action: { appState.toggle() }) {
            Text(primaryLabel)
        }
        .keyboardShortcut("r", modifiers: [.option, .command])

        // While recording, always say which microphone is live and what it is
        // hearing. "Recording" alone is not enough information to trust.
        if appState.state == .recording {
            Divider()
            Text(inputStatus)
            if let warning = appState.deviceWarning {
                Text("⚠ \(warning)")
            }
        }

        // Surface the last recording error, if any, as an informational item.
        if case .error(let message) = appState.state {
            Divider()
            Text("Error: \(message)")
                .foregroundColor(.red)
        }

        Divider()

        // Device choice lives one click away, so a bad input can be fixed
        // mid-session instead of being discovered after the meeting.
        Menu("Microphone: \(devices.displayName(for: settings.inputDeviceUID))") {
            Button {
                settings.inputDeviceUID = AudioDevices.systemDefaultUID
            } label: {
                Text(check(settings.inputDeviceUID == AudioDevices.systemDefaultUID) + "System Default")
            }
            Divider()
            ForEach(devices.devices) { device in
                Button {
                    settings.inputDeviceUID = device.uid
                } label: {
                    Text(check(settings.inputDeviceUID == device.uid) + device.name)
                }
            }
        }

        // In-flight and recently finished transcriptions. Absent entirely when
        // there is nothing to show, so an idle menu looks unchanged.
        if !center.jobs.isEmpty {
            Divider()
            ForEach(center.jobs) { job in
                jobRow(job)
            }
        }

        Divider()

        Button("Meetings…") {
            // Bring the app forward (accessory apps aren't active), then open
            // the browser window.
            NSApplication.shared.activate(ignoringOtherApps: true)
            openWindow(id: "meetings")
        }

        Button("Copy Last Transcript Path") {
            library.reload()
            if let path = library.latest?.folderURL.path {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(path, forType: .string)
            }
        }

        Divider()

        Button("Settings…") {
            // Bring the app forward first — an .accessory (menu-bar-only) app
            // is not active, so a freshly opened window can appear behind others.
            NSApplication.shared.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Quit MeetingRecorder") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    /// One menu row per transcription job.
    ///
    /// Running jobs are plain `Text` (rendered as a non-selectable item);
    /// finished ones become submenus so the useful follow-up actions — reveal,
    /// retry — are one click away without cluttering the top level.
    @ViewBuilder
    private func jobRow(_ job: TranscriptionJob) -> some View {
        switch job.status {
        case .running:
            Text("Transcribing \(job.label)…")

        case .succeeded(let folder):
            Menu("✓ \(job.label)") {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
                Button("Copy Folder Path") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(folder.path, forType: .string)
                }
                Divider()
                Button("Dismiss") { center.dismiss(job.id) }
            }

        case .failed(let message):
            Menu("⚠ \(job.label) — failed") {
                Text(condensed(message))
                Divider()
                Button("Retry") { center.retry(job.id) }
                Button("Dismiss") { center.dismiss(job.id) }
            }
        }
    }

    /// A one-line, bounded version of an engine error for the menu.
    ///
    /// `Transcriber` reports failures with up to 20 lines of stderr attached,
    /// which is exactly what you want in a notification and exactly what you
    /// don't want stretching a menu across the screen.
    private func condensed(_ message: String, limit: Int = 120) -> String {
        let firstLine = message
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? message
        return firstLine.count > limit
            ? firstLine.prefix(limit).trimmingCharacters(in: .whitespaces) + "…"
            : firstLine
    }

    /// The live input status: which device, and whether it is actually hearing
    /// anything. The silent case names how long it has been dead, because "for
    /// 12 seconds" and "for 40 minutes" call for very different reactions.
    private var inputStatus: String {
        let device = appState.activeDeviceName.isEmpty
            ? "microphone"
            : appState.activeDeviceName
        switch appState.micHealth {
        case .silent:
            return "⚠ No audio from \(device) for \(DurationFormat.clock(appState.silentFor))"
        case .healthy, .unknown:
            return "🎙 \(device) · \(Int(appState.level)) dB"
        }
    }

    /// A leading checkmark (or matching blank) so menu rows stay aligned.
    private func check(_ isSelected: Bool) -> String {
        isSelected ? "✓ " : "   "
    }

    /// The label for the primary action button, based on the current state.
    private var primaryLabel: String {
        switch appState.state {
        case .idle, .error:
            return "Start Recording"
        case .recording:
            return "Stop Recording (\(DurationFormat.clock(appState.elapsed)))"
        }
    }
}
