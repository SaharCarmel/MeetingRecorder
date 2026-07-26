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
        // The status-bar pull-down menu. The symbol reflects the current state.
        MenuBarExtra("MeetingRecorder", systemImage: menuBarSymbol) {
            MenuContent()
                .environmentObject(appState)
                .environmentObject(settings)
                .environmentObject(library)
                .environmentObject(center)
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
        }
    }

    /// SF Symbol for the menu-bar icon, reflecting both axes of state.
    ///
    /// Recording outranks everything — it's the live-critical one, and the user
    /// needs to see at a glance that the mic is hot even while older meetings
    /// are still transcribing behind it.
    private var menuBarSymbol: String {
        if case .recording = appState.state { return "record.circle.fill" }
        if center.activeCount > 0 { return "waveform" }
        if case .error = appState.state { return "exclamationmark.triangle" }
        return "mic"
    }
}
