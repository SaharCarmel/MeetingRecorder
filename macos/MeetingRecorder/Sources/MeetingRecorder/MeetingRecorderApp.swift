import SwiftUI
import AppKit

/// The main entry point for the MeetingRecorder menu-bar app.
///
/// This is a menu-bar-only (`.accessory`) agent app: it has no Dock icon and
/// lives entirely in the system status bar. It owns the shared `SettingsStore`
/// and the `AppState` that drives recording/transcription, and declares the two
/// scenes the app needs: a `MenuBarExtra` pull-down menu and the `Settings`
/// window.
@main
struct MeetingRecorderApp: App {
    /// Handles launch-time restore of unfinished transcriptions and the
    /// quit-while-busy warning.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Persisted user settings (API keys, paths, toggles). Shared singleton
    /// wrapped as a `StateObject` so SwiftUI observes its `@Published` fields.
    @StateObject private var settings = SettingsStore.shared

    /// Recording state machine, constructed from the settings store.
    @StateObject private var appState: AppState

    /// The background transcription jobs. Shared singleton so `AppDelegate`
    /// sees the same instance the UI does.
    @StateObject private var center = TranscriptionCenter.shared

    /// The browsable library of saved transcripts.
    @StateObject private var library: LibraryStore

    /// The list of selectable microphones, kept live as devices come and go.
    @StateObject private var devices = AudioDevices.shared

    init() {
        // Build AppState + LibraryStore from the shared settings store.
        let settingsStore = SettingsStore.shared
        _settings = StateObject(wrappedValue: settingsStore)
        _appState = StateObject(
            wrappedValue: AppState(settings: settingsStore, center: TranscriptionCenter.shared)
        )
        _library = StateObject(wrappedValue: LibraryStore(settings: settingsStore))

        // Menu-bar-only agent app: no Dock icon, no main menu bar presence.
        // Use `NSApplication.shared` (not `NSApp`) here: during `App.init()` the
        // `NSApp` global is still nil, so touching it would crash. Accessing
        // `.shared` forces the application object to be created.
        NSApplication.shared.setActivationPolicy(.accessory)
        // Ask for notification permission up front so completion/error
        // notifications can be delivered later.
        Notifications.requestAuthorization()
    }

    var body: some Scene {
        // The status-bar pull-down menu. The label is a live level meter while
        // recording, so a dead microphone is visible without opening anything.
        MenuBarExtra {
            MenuContent()
                .environmentObject(appState)
                .environmentObject(settings)
                .environmentObject(library)
                .environmentObject(center)
                .environmentObject(devices)
        } label: {
            MenuBarMeter(
                levels: appState.levelHistory,
                isRecording: appState.state == .recording,
                health: appState.micHealth,
                isTranscribing: center.activeCount > 0,
                hasError: isErrored
            )
        }
        .menuBarExtraStyle(.menu)

        // The transcript browser window (opened via the menu's "Meetings…" button).
        Window("Meetings", id: "meetings") {
            LibraryView()
                .environmentObject(library)
                .environmentObject(settings)
        }

        // The Settings window (opened via the menu's Settings button).
        Settings {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(devices)
        }
    }

    /// Whether the last recording attempt failed, for the idle icon. Recording
    /// still outranks everything: while the mic is hot the meter is shown
    /// regardless of what is transcribing behind it.
    private var isErrored: Bool {
        if case .error = appState.state { return true }
        return false
    }
}
