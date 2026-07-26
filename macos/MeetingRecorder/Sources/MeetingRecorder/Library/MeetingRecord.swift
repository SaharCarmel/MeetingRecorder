import Foundation

/// Posted (by `AppState`) after a transcript is successfully saved, so the
/// library can refresh itself.
extension Notification.Name {
    static let meetingSaved = Notification.Name("com.saharcarmel.meetingrecorder.meetingSaved")
}

/// Decoded `metadata.json` for one meeting, as written by the Python engine
/// (`storage.py`). Field names are snake_case on disk.
struct MeetingMetadata: Codable {
    let title: String
    let slug: String
    let date: String
    let sourceAudio: String?
    let durationSeconds: Double?
    let durationHuman: String?
    let language: String?
    let transcription: TranscriptionInfo?
    let wordCount: Int?
    let speakers: String?
    let summary: SummaryInfo?

    enum CodingKeys: String, CodingKey {
        case title, slug, date
        case sourceAudio = "source_audio"
        case durationSeconds = "duration_seconds"
        case durationHuman = "duration_human"
        case language, transcription
        case wordCount = "word_count"
        case speakers, summary
    }
}

struct TranscriptionInfo: Codable {
    let provider: String?
    let model: String?
    let chunks: Int?
}

/// The optional AI-summary block produced by the GPT-5.6 Luna step.
struct SummaryInfo: Codable {
    let model: String?
    let text: String?
    let topics: [String]?
    let decisions: [String]?
    let actionItems: [String]?
    let participantsEstimate: Int?
    let languages: [String]?

    enum CodingKeys: String, CodingKey {
        case model, text, topics, decisions
        case actionItems = "action_items"
        case participantsEstimate = "participants_estimate"
        case languages
    }
}

/// A view-model wrapping a meeting's on-disk folder and decoded metadata.
struct MeetingRecord: Identifiable {
    /// Stable id = the meeting slug (folder name).
    let id: String
    /// The meeting folder, e.g. `~/MeetingTranscripts/2026-07-21-foo/`.
    let folderURL: URL
    let metadata: MeetingMetadata

    var title: String { metadata.title }
    var date: String { metadata.date }
    var durationHuman: String { metadata.durationHuman ?? "" }
    var language: String { metadata.language ?? "" }
    var wordCount: Int { metadata.wordCount ?? 0 }
    var model: String { metadata.transcription?.model ?? "" }
    var summary: SummaryInfo? { metadata.summary }

    /// `true` when a non-empty AI summary is present.
    var isSummarized: Bool { !(metadata.summary?.text ?? "").isEmpty }

    var transcriptURL: URL { folderURL.appendingPathComponent("transcript.md") }
    var metadataURL: URL { folderURL.appendingPathComponent("metadata.json") }
    var summaryURL: URL? {
        let u = folderURL.appendingPathComponent("summary.md")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
}
