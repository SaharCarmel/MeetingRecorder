import SwiftUI

/// A "test this microphone" control for the Settings window.
///
/// Checking an input takes five seconds here and an hour of lost meeting
/// otherwise, which is the entire argument for its existence: a microphone that
/// has been hogged by another process, muted, or unplugged looks completely
/// normal until someone actually reads its level.
struct MicrophoneTestMeter: View {

    /// The device to listen to, as an `AVCaptureDevice.uniqueID`.
    let deviceUID: String

    @StateObject private var monitor = MicrophoneMonitor()

    var body: some View {
        HStack(spacing: 12) {
            Button(monitor.isRunning ? "Stop Test" : "Test Microphone") {
                Task {
                    if monitor.isRunning {
                        await monitor.stop()
                    } else {
                        monitor.start(deviceUID: deviceUID)
                    }
                }
            }

            if let error = monitor.error {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.callout)
            } else if monitor.isRunning {
                LevelBar(level: monitor.level)
                Text(verdict)
                    .font(.callout)
                    .foregroundStyle(monitor.isHearingAudio ? .green : .orange)
            }
        }
        // Switching devices mid-test should listen to the new one, not keep
        // reporting the old one's level.
        .onChange(of: deviceUID) { _, newValue in
            guard monitor.isRunning else { return }
            Task {
                await monitor.stop()
                monitor.start(deviceUID: newValue)
            }
        }
        .onDisappear {
            Task { await monitor.stop() }
        }
    }

    private var verdict: String {
        guard let level = monitor.level else { return "Starting…" }
        return monitor.isHearingAudio
            ? "Hearing you (\(Int(level)) dB)"
            : "No signal — say something"
    }
}

/// A simple horizontal level bar, filled in proportion to the input level.
private struct LevelBar: View {
    let level: Float?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(fraction > 0.05 ? Color.green : Color.orange)
                    .frame(width: max(2, geometry.size.width * fraction))
            }
        }
        .frame(width: 120, height: 6)
    }

    /// Maps dBFS onto 0…1 using the same floor as the menu-bar meter, so the
    /// two readouts agree with one another.
    private var fraction: CGFloat {
        guard let level else { return 0 }
        let floor = AppState.levelFloor
        let clamped = min(max(level, floor), 0)
        return CGFloat((clamped - floor) / (0 - floor))
    }
}

/// Drives a short-lived capture purely to read levels.
@MainActor
final class MicrophoneMonitor: ObservableObject {

    @Published private(set) var level: Float?
    @Published private(set) var error: String?
    @Published private(set) var isRunning = false

    private let recorder = AudioRecorder()
    private var timer: Timer?

    /// Whether the input is above the same threshold the recording watchdog uses.
    var isHearingAudio: Bool {
        (level ?? AppState.levelFloor) > AppState.silenceThreshold
    }

    func start(deviceUID: String) {
        guard !isRunning else { return }
        error = nil
        level = nil
        do {
            try recorder.startMonitoring(deviceUID: deviceUID)
        } catch {
            self.error = error.localizedDescription
            return
        }
        isRunning = true
        let t = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.level = max(self.recorder.currentLevel ?? AppState.levelFloor, AppState.levelFloor)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() async {
        timer?.invalidate()
        timer = nil
        guard isRunning else { return }
        isRunning = false
        // Discards the throwaway file the monitoring capture wrote.
        await recorder.stopMonitoring()
        level = nil
    }
}
