import Foundation

/// One background transcription of a finished recording.
///
/// Recording is exclusive — there is a single microphone — but transcription is
/// not: several of these run at once so a new meeting can start the moment the
/// previous one stops. Each job owns its own audio file, status, and label.
struct TranscriptionJob: Identifiable {

    /// Where a job is in its (short) lifecycle. Terminal states linger in the
    /// menu until the user reveals, retries, or dismisses them.
    enum Status {
        case running
        case succeeded(folder: URL)
        case failed(message: String)
    }

    let id: UUID
    /// What the user sees in the menu, e.g. `14:32 · 23m`. Recorded start time
    /// plus length identifies a meeting well enough before its title exists —
    /// the real title only appears once the engine has run.
    let label: String
    let audioURL: URL
    let recordedAt: Date
    let duration: TimeInterval
    var status: Status

    init(
        id: UUID = UUID(),
        label: String,
        audioURL: URL,
        recordedAt: Date,
        duration: TimeInterval,
        status: Status = .running
    ) {
        self.id = id
        self.label = label
        self.audioURL = audioURL
        self.recordedAt = recordedAt
        self.duration = duration
        self.status = status
    }

    var isRunning: Bool {
        if case .running = status { return true }
        return false
    }

    /// Builds the menu label for a recording that just finished.
    static func makeLabel(recordedAt: Date, duration: TimeInterval) -> String {
        "\(DurationFormat.timeOfDay(recordedAt)) · \(DurationFormat.compact(duration))"
    }
}
