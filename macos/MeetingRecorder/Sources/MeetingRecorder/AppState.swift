import Foundation
import AppKit
import SwiftUI
import Carbon.HIToolbox

/// The state of the microphone. Transcription is deliberately absent: it is not
/// a state of the recorder but a set of independent background jobs owned by
/// `TranscriptionCenter`, so that stopping one meeting never blocks starting the
/// next.
enum RecordingState: Equatable {
    case idle
    case recording
    /// A *recording* failure (permission denied, capture failed). Transcription
    /// failures live on their own job, not here.
    case error(String)
}

/// The central state machine and orchestrator for MeetingRecorder.
///
/// Owns the recording lifecycle: it wires together `AudioRecorder`,
/// `TranscriptionCenter`, `Notifications`, and `SettingsStore`, and exposes a
/// single `toggle()` entry point that is also bound to the global
/// Option+Command+R hot key.
///
/// Recording is exclusive — one microphone, one recording — but it is never
/// gated on transcription: `toggle()` hands the finished audio to the
/// transcription center and returns to `.idle` immediately.
@MainActor
final class AppState: ObservableObject {
    /// Whether the microphone is currently capturing.
    @Published var state: RecordingState = .idle
    /// Seconds elapsed since the current recording started (0 when not recording).
    @Published var elapsed: TimeInterval = 0

    private let settings: SettingsStore
    private let center: TranscriptionCenter
    private let recorder = AudioRecorder()

    private var timer: Timer?
    private var startedAt: Date?
    private var currentAudioURL: URL?
    private var hotKey: HotKey?
    /// Guards the async gap between requesting mic permission and entering
    /// `.recording`.
    private var isStarting = false

    /// - Parameters:
    ///   - settings: the shared settings store used to snapshot config at the
    ///     moment a transcription is launched.
    ///   - center: receives finished recordings and transcribes them in the
    ///     background.
    init(settings: SettingsStore, center: TranscriptionCenter) {
        self.settings = settings
        self.center = center
        // Register the global Option+Command+R toggle shortcut.
        self.hotKey = HotKey(
            keyCode: 15,
            modifiers: UInt32(optionKey | cmdKey)
        ) { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
    }

    /// Primary action: start recording when idle, or stop and hand off to
    /// transcription when recording. Never a no-op — however many
    /// transcriptions are in flight, the next meeting can always start.
    func toggle() {
        switch state {
        case .idle, .error:
            start()
        case .recording:
            stopAndSubmit()
        }
    }

    /// Requests microphone access and begins recording.
    private func start() {
        // `state` only becomes `.recording` after the permission check awaits,
        // so a fast double-toggle could otherwise start two recorders and leave
        // an orphaned file behind.
        guard !isStarting else { return }
        isStarting = true

        Task {
            defer { isStarting = false }

            let granted = await AudioRecorder.requestPermission()
            guard granted else {
                state = .error("Microphone access denied")
                Notifications.notifyError("Microphone access denied. Enable it in System Settings > Privacy.")
                return
            }
            do {
                let url = try recorder.startRecording()
                currentAudioURL = url
                startedAt = Date()
                elapsed = 0
                state = .recording
                startTimer()
            } catch {
                state = .error(error.localizedDescription)
                Notifications.notifyError("Could not start recording: \(error.localizedDescription)")
            }
        }
    }

    /// Stops recording and hands the audio to the transcription center.
    ///
    /// Returns to `.idle` synchronously: the transcription runs as an
    /// independent background job, so the user can start the next meeting
    /// straight away.
    private func stopAndSubmit() {
        stopTimer()
        let finished = recorder.stopRecording() ?? currentAudioURL
        let recordedAt = startedAt ?? Date()
        let duration = elapsed
        currentAudioURL = nil
        startedAt = nil

        state = .idle
        elapsed = 0

        guard let audio = finished else {
            state = .error("No audio was captured")
            Notifications.notifyError("No audio was captured.")
            return
        }

        center.submit(
            audio: audio,
            label: TranscriptionJob.makeLabel(recordedAt: recordedAt, duration: duration),
            recordedAt: recordedAt,
            duration: duration,
            settings: settings.snapshot()
        )
    }

    /// Opens the standard SwiftUI Settings window.
    func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        // macOS 14+ uses "showSettingsWindow:"; earlier releases use
        // "showPreferencesWindow:". Try the modern selector first.
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    // MARK: - Elapsed timer

    private func startTimer() {
        stopTimer()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let started = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(started)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
