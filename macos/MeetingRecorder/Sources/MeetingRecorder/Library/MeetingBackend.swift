import Foundation

/// Where meetings actually live.
///
/// Today that's folders in the user's transcripts directory. The plan is to
/// move transcripts to a shared remote service so a whole team can reach the
/// same library, so every read and write goes through this protocol: swapping
/// local files for a network backend should be one new conformance, not a
/// change to `LibraryStore` and every view. Nothing above this layer may touch
/// `FileManager` or spawn the engine directly.
///
/// Marked `@MainActor` to match `LibraryStore`. The methods are `async`, so a
/// remote implementation's network waits suspend and free the main thread
/// rather than blocking it.
@MainActor
protocol MeetingBackend {
    /// Every stored meeting, newest first.
    func loadAll() async throws -> [MeetingRecord]

    /// Removes a meeting. Throwing means nothing was removed.
    func delete(_ meeting: MeetingRecord) async throws

    /// Label for the confirming button, e.g. "Move to Trash".
    ///
    /// Backend-supplied because "delete" doesn't mean the same thing
    /// everywhere: locally it's recoverable from the Trash, whereas a remote
    /// backend might soft-delete, or remove the meeting for everyone at once.
    /// The confirmation should promise whatever will actually happen instead of
    /// hard-coding today's answer.
    var deleteVerb: String { get }

    /// One sentence spelling out the consequence, shown beneath the prompt.
    var deleteConsequence: String { get }

    /// What just happened, past tense, e.g. "moved to Trash". Used for the
    /// VoiceOver announcement: a row silently vanishing from the list is
    /// invisible to a screen reader, so the result has to be spoken.
    var deletePastTense: String { get }
}

/// Meetings as folders on this Mac — the layout the Python engine writes and
/// `README.md` documents.
struct LocalFileMeetingBackend: MeetingBackend {
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
    }

    var deleteVerb: String { "Move to Trash" }

    var deleteConsequence: String {
        "The transcript, summary, and metadata move to the Trash. You can put them back from Finder."
    }

    var deletePastTense: String { "moved to Trash" }

    /// The transcripts root, with `~` expanded.
    private var transcriptsDir: URL {
        URL(fileURLWithPath: (settings.transcriptsDir as NSString).expandingTildeInPath)
    }

    /// Rescans the transcripts directory, decoding each subfolder's
    /// `metadata.json`. A folder that can't be read is skipped rather than
    /// failing the whole scan — one half-written meeting shouldn't empty the
    /// library.
    func loadAll() async throws -> [MeetingRecord] {
        let fm = FileManager.default
        let dir = transcriptsDir
        var records: [MeetingRecord] = []

        let subs = (try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let decoder = JSONDecoder()
        for sub in subs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let metaURL = sub.appendingPathComponent("metadata.json")
            guard let data = try? Data(contentsOf: metaURL),
                  let meta = try? decoder.decode(MeetingMetadata.self, from: data)
            else { continue }
            records.append(MeetingRecord(id: meta.slug, folderURL: sub, metadata: meta))
        }

        // Newest first: sort by date then slug, descending.
        records.sort { lhs, rhs in
            lhs.date != rhs.date ? lhs.date > rhs.date : lhs.id > rhs.id
        }

        return records
    }

    /// Trashes the meeting folder, then asks the engine to drop it from the
    /// manifest.
    func delete(_ meeting: MeetingRecord) async throws {
        // Trash rather than `removeItem`: a transcript is often the only
        // surviving record of an hour-long meeting, the audio is deleted after
        // transcription, and the app has no undo stack of its own. Finder's
        // Trash is a free one. This is why the delete isn't fire-and-forget
        // like the audio cleanup in `TranscriptionCenter` — the user asked for
        // this one, so a failure has to reach them rather than being swallowed.
        try FileManager.default.trashItem(at: meeting.folderURL, resultingItemURL: nil)

        // Best-effort, deliberately: the app reads the per-meeting
        // `metadata.json` files and never the manifest, so the library is
        // already correct at this point. A failure here costs other tools a
        // stale `index.json` entry, not a broken app — worth a log, not an
        // error the user has to act on when their meeting is already gone.
        do {
            try await Transcriber.removeFromIndex(
                slug: meeting.metadata.slug, settings: settings.snapshot())
        } catch {
            print("warning: index.json cleanup failed for \(meeting.metadata.slug): \(error.localizedDescription)")
        }
    }
}
