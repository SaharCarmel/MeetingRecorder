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

/// Whether audio is actually arriving, as opposed to whether a recording exists.
///
/// These are not the same question, and conflating them is what let three
/// meetings be captured as an hour of silence each: the recorder was running,
/// the timer was counting, and the microphone was delivering nothing.
enum MicHealth: Equatable {
    /// Not recording, or not yet enough signal to judge.
    case unknown
    /// Audio is arriving.
    case healthy
    /// Nothing above the silence floor for `AppState.silenceGrace` seconds.
    case silent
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

    /// Most recent input level in dBFS, and a short rolling history of the same
    /// — the history is what the menu-bar meter draws.
    @Published private(set) var level: Float = AppState.levelFloor
    @Published private(set) var levelHistory: [Float] =
        Array(repeating: AppState.levelFloor, count: AppState.meterBars)

    /// Whether audio is actually flowing. Drives the menu-bar warning.
    @Published private(set) var micHealth: MicHealth = .unknown
    /// How long the input has been silent, for the menu's status row.
    @Published private(set) var silentFor: TimeInterval = 0

    /// Name of the device being recorded from, for the menu's status row.
    @Published private(set) var activeDeviceName: String = ""
    /// A device-level caveat worth showing: a fallback, or another app holding
    /// the microphone. Cleared when the next recording starts cleanly.
    @Published private(set) var deviceWarning: String?

    /// Number of bars in the menu-bar meter. Five chunky bars read far better
    /// at menu-bar size than the eight hairlines this started with.
    static let meterBars = 5
    /// dBFS floor for display. Quiet speech sits well above this.
    static let levelFloor: Float = -60
    /// Level at or below which we treat the input as delivering nothing.
    static let silenceThreshold: Float = -55
    /// How long silence must persist before we call the microphone dead. Long
    /// enough to sit through a genuine pause, short enough to catch the problem
    /// in the first minute of a meeting rather than the last.
    static let silenceGrace: TimeInterval = 20
    /// Meter refresh rate. Fast enough to look alive, slow enough that the
    /// status item is not redrawing constantly.
    private static let meterInterval: TimeInterval = 0.1

    private let settings: SettingsStore
    private let center: TranscriptionCenter
    private let recorder = AudioRecorder()

    private var timer: Timer?
    private var startedAt: Date?
    private var currentAudioURL: URL?
    private var hotKey: HotKey?
    /// When audio was last heard above the silence threshold.
    private var lastAudibleAt: Date?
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
            Task { await stopAndSubmit() }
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
                let started = try recorder.startRecording(deviceUID: settings.inputDeviceUID)
                currentAudioURL = started.url
                activeDeviceName = started.deviceName
                deviceWarning = Self.warning(for: started)
                startedAt = Date()
                elapsed = 0
                resetLevels()
                state = .recording
                startTimer()
            } catch {
                state = .error(error.localizedDescription)
                Notifications.notifyError("Could not start recording: \(error.localizedDescription)")
            }
        }
    }

    /// The caveat to display for a recording that started, but not cleanly.
    ///
    /// Both cases still produce a running recorder, which is exactly why they
    /// have to be shown rather than logged.
    private static func warning(for started: AudioRecorder.StartResult) -> String? {
        if let hog = started.hogOwner {
            return "\(hog) is holding the microphone — audio may be silent"
        }
        if started.didFallBack {
            return "Chosen microphone unavailable — using \(started.deviceName)"
        }
        return nil
    }

    /// Stops recording and hands the audio to the transcription center.
    ///
    /// Returns to `.idle` as soon as the file is finalised: the transcription
    /// runs as an independent background job, so the user can start the next
    /// meeting straight away.
    private func stopAndSubmit() async {
        stopTimer()
        let recordedAt = startedAt ?? Date()
        let duration = elapsed
        startedAt = nil

        // `stopRecording` awaits AVFoundation finalising the MPEG-4 container;
        // handing the URL over any earlier would submit a truncated file.
        let finished = await recorder.stopRecording() ?? currentAudioURL
        currentAudioURL = nil

        state = .idle
        elapsed = 0
        resetLevels()
        micHealth = .unknown
        activeDeviceName = ""
        deviceWarning = nil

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

    // MARK: - Meter and silence watchdog

    /// One timer drives both the elapsed clock and the level meter. It ticks at
    /// meter speed; `elapsed` is only republished when the whole second changes,
    /// so the menu's clock text isn't rewritten ten times a second.
    private func startTimer() {
        stopTimer()
        lastAudibleAt = Date()
        let t = Timer.scheduledTimer(withTimeInterval: Self.meterInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let started = startedAt else { return }

        let seconds = Date().timeIntervalSince(started)
        if Int(seconds) != Int(elapsed) {
            elapsed = seconds
        }

        let sample = max(recorder.currentLevel ?? Self.levelFloor, Self.levelFloor)
        level = sample
        levelHistory.removeFirst()
        levelHistory.append(sample)

        // Anything above the threshold proves the device is alive, so a
        // microphone that recovers clears the warning by itself.
        if sample > Self.silenceThreshold {
            lastAudibleAt = Date()
            silentFor = 0
            micHealth = .healthy
            return
        }

        silentFor = Date().timeIntervalSince(lastAudibleAt ?? Date())
        if silentFor >= Self.silenceGrace {
            micHealth = .silent
        }
    }

    private func resetLevels() {
        level = Self.levelFloor
        levelHistory = Array(repeating: Self.levelFloor, count: Self.meterBars)
        silentFor = 0
        lastAudibleAt = nil
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
