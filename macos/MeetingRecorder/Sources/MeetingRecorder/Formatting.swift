import Foundation

/// Shared duration formatting, used by the live elapsed timer in the menu and
/// by the labels attached to background transcription jobs.
enum DurationFormat {

    /// A running clock: `MM:SS`, widening to `H:MM:SS` past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// A compact, human-readable length: `45s`, `23m`, `1h04m`.
    static func compact(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return String(format: "%dh%02dm", hours, minutes)
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(total)s"
    }

    /// The wall-clock time a recording started, e.g. `14:32`.
    static func timeOfDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
