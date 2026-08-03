import AppKit
import SwiftUI

/// The menu-bar icon: a chunky level meter while recording, a plain glyph otherwise.
///
/// This exists because a static "recording" indicator is indistinguishable from
/// a broken one. A red dot looks identical whether the microphone is delivering
/// speech or an hour of digital silence — and on 2026-08-02 it looked identical
/// for two hours straight. Bars that visibly dance while someone talks make "it
/// is working" something you can read at a glance rather than assume.
///
/// Drawn into an `NSImage` rather than built from SwiftUI shapes, for two
/// reasons found the hard way: SwiftUI renders `MenuBarExtra` labels as
/// *template* images, which silently discards colour — so a red or amber tint
/// never survives to the screen — and hairline shapes that look fine in a
/// preview read as an illegible shimmer at menu-bar size.
struct MenuBarMeter: View {

    /// Newest-last level history in dBFS, from `AppState.levelHistory`.
    let levels: [Float]
    let isRecording: Bool
    let health: MicHealth
    /// Whether any transcription job is still running.
    let isTranscribing: Bool
    let hasError: Bool

    var body: some View {
        if isRecording {
            Image(nsImage: Self.meterImage(levels: levels, health: health))
        } else {
            Image(systemName: idleSymbol)
        }
    }

    /// Idle icon keeps the previous behaviour: transcription progress outranks
    /// a plain idle mic, and a recording error outranks both.
    private var idleSymbol: String {
        if hasError { return "exclamationmark.triangle" }
        if isTranscribing { return "waveform" }
        return "mic"
    }

    // MARK: - Drawing

    /// Bars are deliberately thick. The first attempt used 2pt bars and was
    /// unreadable in situ; at menu-bar scale legibility beats fidelity.
    private static let barWidth: CGFloat = 3
    private static let barSpacing: CGFloat = 2
    private static let maxBarHeight: CGFloat = 14
    /// Kept visible so a silent meter still reads as a meter rather than a gap.
    private static let minBarHeight: CGFloat = 2

    static func meterImage(levels: [Float], health: MicHealth) -> NSImage {
        let bars = levels.suffix(AppState.meterBars)
        let width = CGFloat(bars.count) * barWidth + CGFloat(max(bars.count - 1, 0)) * barSpacing
        let size = NSSize(width: width, height: maxBarHeight)

        let image = NSImage(size: size, flipped: false) { _ in
            let colour: NSColor = health == .silent ? .systemOrange : .systemGreen
            colour.setFill()

            for (index, level) in bars.enumerated() {
                let height = barHeight(for: level)
                let rect = NSRect(
                    x: CGFloat(index) * (barWidth + barSpacing),
                    // Grow from the vertical centre so the meter reads as a
                    // level, not as something sliding off the baseline.
                    y: (maxBarHeight - height) / 2,
                    width: barWidth,
                    height: height
                )
                NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            }
            return true
        }
        // Template images are recoloured by the system to match the menu bar,
        // which would throw away the green/amber distinction that carries the
        // entire signal.
        image.isTemplate = false
        return image
    }

    /// Maps dBFS onto bar height. `AppState.levelFloor` is the bottom of the
    /// scale and 0 dBFS the top, so ordinary speech visibly moves the bars.
    private static func barHeight(for level: Float) -> CGFloat {
        let floor = AppState.levelFloor
        let clamped = min(max(level, floor), 0)
        let fraction = CGFloat((clamped - floor) / (0 - floor))
        return minBarHeight + fraction * (maxBarHeight - minBarHeight)
    }
}
