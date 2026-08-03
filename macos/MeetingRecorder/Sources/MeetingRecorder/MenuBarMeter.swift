import SwiftUI

/// The menu-bar icon: a live level meter while recording, a plain glyph otherwise.
///
/// This exists because a static "recording" indicator is indistinguishable from
/// a broken one. A red dot looks identical whether the microphone is delivering
/// speech or an hour of digital silence — and on 2026-08-02 it looked identical
/// for two hours straight. Bars that move with the speaker's voice make "it is
/// working" something the user can see at a glance rather than assume.
struct MenuBarMeter: View {

    /// Newest-last level history in dBFS, from `AppState.levelHistory`.
    let levels: [Float]
    let isRecording: Bool
    let health: MicHealth
    /// Whether any transcription job is still running.
    let isTranscribing: Bool
    let hasError: Bool

    /// Menu-bar items get roughly 16pt of height to play with.
    private let barHeight: CGFloat = 13
    private let barWidth: CGFloat = 2
    private let barSpacing: CGFloat = 1.5
    /// Kept visible so a silent meter still reads as a meter, not a blank gap.
    private let minimumBarHeight: CGFloat = 1.5

    var body: some View {
        if isRecording {
            HStack(spacing: 3) {
                meter
                if health == .silent {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolEffect(.pulse)
                }
            }
            .foregroundStyle(tint)
        } else {
            Image(systemName: idleSymbol)
        }
    }

    private var meter: some View {
        HStack(alignment: .center, spacing: barSpacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .frame(width: barWidth, height: height(for: level))
            }
        }
        .frame(height: barHeight, alignment: .center)
    }

    /// Amber the moment the watchdog decides nothing is arriving; red otherwise,
    /// matching the familiar "recording" colour.
    private var tint: Color {
        health == .silent ? .orange : .red
    }

    /// Idle icon keeps the previous behaviour: transcription progress outranks
    /// a plain idle mic, and a recording error outranks both.
    private var idleSymbol: String {
        if hasError { return "exclamationmark.triangle" }
        if isTranscribing { return "waveform" }
        return "mic"
    }

    /// Maps dBFS onto bar height. `AppState.levelFloor` is the bottom of the
    /// scale and 0 dBFS the top, so quiet speech still visibly moves the bars.
    private func height(for level: Float) -> CGFloat {
        let floor = AppState.levelFloor
        let clamped = min(max(level, floor), 0)
        let fraction = CGFloat((clamped - floor) / (0 - floor))
        return minimumBarHeight + fraction * (barHeight - minimumBarHeight)
    }
}
