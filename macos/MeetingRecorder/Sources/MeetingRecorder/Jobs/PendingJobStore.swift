import Foundation

/// A transcription that had not finished yet, as recorded on disk.
///
/// Note what is *absent*: the `RecorderSettings` snapshot the job was launched
/// with. That struct carries the OpenAI key, which lives in the Keychain and
/// must not be copied into a plaintext file. A restored job takes a fresh
/// snapshot from `SettingsStore` instead.
struct PendingJob: Codable {
    let id: UUID
    let audioPath: String
    let label: String
    let recordedAt: Date
    let duration: TimeInterval
}

/// Durable record of in-flight transcriptions, so quitting (or crashing)
/// mid-transcription doesn't silently lose a meeting.
///
/// Stored at
/// `~/Library/Application Support/MeetingRecorder/pending-jobs.json`, alongside
/// the `recordings/` folder the audio itself lives in. Entries are added on
/// submit and removed once a job reaches a terminal state, so the file is empty
/// whenever nothing is running.
enum PendingJobStore {

    /// Reads the recorded jobs. Returns empty on any read/decode failure —
    /// a corrupt file should never block the app from launching.
    static func load() -> [PendingJob] {
        guard let url = fileURL(),
              let data = try? Data(contentsOf: url),
              let jobs = try? JSONDecoder().decode([PendingJob].self, from: data)
        else { return [] }
        return jobs
    }

    static func add(_ job: PendingJob) {
        var jobs = load().filter { $0.id != job.id }
        jobs.append(job)
        write(jobs)
    }

    static func remove(id: UUID) {
        write(load().filter { $0.id != id })
    }

    // MARK: - Helpers

    private static func write(_ jobs: [PendingJob]) {
        guard let url = fileURL() else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(jobs) else { return }
        // Atomic so a crash mid-write can't leave a truncated file behind.
        try? data.write(to: url, options: .atomic)
    }

    /// `.../Application Support/MeetingRecorder/pending-jobs.json`, creating the
    /// containing directory if needed.
    private static func fileURL() -> URL? {
        let fm = FileManager.default
        guard let appSupport = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }

        let dir = appSupport.appendingPathComponent("MeetingRecorder", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending-jobs.json", isDirectory: false)
    }
}
