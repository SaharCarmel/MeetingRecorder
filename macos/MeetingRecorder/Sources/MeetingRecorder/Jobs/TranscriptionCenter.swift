import Foundation

/// Owns every background transcription.
///
/// This is the half of the old single-slot state machine that used to block
/// recording: stopping a recording now *submits* a job here and returns
/// immediately, so the next meeting can start a second later. Jobs run fully in
/// parallel — one unstructured `Task` each, no queue and no concurrency limit —
/// because the work is dominated by network waits on OpenAI rather than local
/// CPU.
///
/// Two engine processes writing the same transcripts directory at once is
/// therefore normal, not exceptional; the Python side (`storage.py`) claims its
/// meeting folder atomically and updates `index.json` under a file lock.
@MainActor
final class TranscriptionCenter: ObservableObject {

    /// Shared instance: `AppDelegate` reaches it for launch-restore and the
    /// quit warning, where no SwiftUI environment is available. Matches the
    /// existing `SettingsStore.shared` convention.
    static let shared = TranscriptionCenter()

    /// Newest first — the order the menu renders.
    @Published private(set) var jobs: [TranscriptionJob] = []

    /// How many completed rows are kept before the oldest are pruned, so the
    /// menu can't grow without bound over a long day. Failures are never pruned
    /// automatically; they wait for a retry or a dismissal.
    private static let maxFinishedRows = 5

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private let settings: SettingsStore

    init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    /// Number of transcriptions currently in flight.
    var activeCount: Int {
        jobs.filter(\.isRunning).count
    }

    // MARK: - Submitting

    /// Queues a finished recording for transcription and starts it immediately.
    func submit(
        audio: URL,
        label: String,
        recordedAt: Date,
        duration: TimeInterval,
        settings snapshot: RecorderSettings
    ) {
        let job = TranscriptionJob(
            label: label,
            audioURL: audio,
            recordedAt: recordedAt,
            duration: duration
        )
        jobs.insert(job, at: 0)
        remember(job)
        run(job, settings: snapshot)
    }

    /// Re-runs a failed job. The audio survives a failure (it is only deleted on
    /// the success path), so this usually just needs the user to have fixed
    /// whatever broke — typically a missing or expired API key.
    func retry(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs[index]
        guard !job.isRunning else { return }

        guard FileManager.default.fileExists(atPath: job.audioURL.path) else {
            jobs[index].status = .failed(message: "The recording is no longer on disk.")
            return
        }

        jobs[index].status = .running
        remember(job)
        run(job, settings: settings.snapshot())
    }

    /// Clears a finished or failed row from the menu. Running jobs are never
    /// dismissed — the menu offers no such action for them.
    func dismiss(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), !job.isRunning else { return }
        jobs.removeAll { $0.id == id }
    }

    /// Re-queues transcriptions that were still running when the app last
    /// exited. Entries whose audio has since disappeared are pruned silently.
    func restorePending() {
        let fm = FileManager.default
        var restored: [TranscriptionJob] = []

        for pending in PendingJobStore.load() {
            let audio = URL(fileURLWithPath: pending.audioPath)
            guard fm.fileExists(atPath: audio.path) else {
                PendingJobStore.remove(id: pending.id)
                continue
            }
            restored.append(
                TranscriptionJob(
                    id: pending.id,
                    label: pending.label,
                    audioURL: audio,
                    recordedAt: pending.recordedAt,
                    duration: pending.duration
                )
            )
        }

        guard !restored.isEmpty else { return }
        restored.sort { $0.recordedAt > $1.recordedAt }
        jobs.insert(contentsOf: restored, at: 0)

        let snapshot = settings.snapshot()
        for job in restored {
            run(job, settings: snapshot)
        }
    }

    // MARK: - Running

    private func run(_ job: TranscriptionJob, settings snapshot: RecorderSettings) {
        let id = job.id
        let audio = job.audioURL
        let label = job.label

        // Created from a @MainActor context, so the task body is main-actor
        // isolated too: the `await` suspends while the engine subprocess runs on
        // a background queue, and every mutation below lands back on the main
        // actor without an explicit hop.
        tasks[id] = Task { [weak self] in
            do {
                let folder = try await Transcriber.transcribe(audio: audio, settings: snapshot)
                if !snapshot.keepAudio {
                    try? FileManager.default.removeItem(at: audio)
                }
                guard let self else { return }
                self.finish(id: id, status: .succeeded(folder: folder))
                Notifications.notifyCompleted(title: "Transcript ready — \(label)", folder: folder)
                // Let the library window refresh itself.
                NotificationCenter.default.post(name: .meetingSaved, object: folder)
            } catch {
                guard let self else { return }
                // The audio is deliberately left on disk so the job can be retried.
                self.finish(id: id, status: .failed(message: error.localizedDescription))
                Notifications.notifyError("\(label) — transcription failed: \(error.localizedDescription)")
            }
        }
    }

    private func finish(id: UUID, status: TranscriptionJob.Status) {
        tasks[id] = nil
        PendingJobStore.remove(id: id)
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].status = status
        pruneFinished()
    }

    /// Drops all but the newest `maxFinishedRows` succeeded rows. `jobs` is
    /// newest-first, so counting forward and removing the overflow keeps the
    /// most recent ones.
    private func pruneFinished() {
        var kept = 0
        jobs.removeAll { job in
            guard case .succeeded = job.status else { return false }
            kept += 1
            return kept > Self.maxFinishedRows
        }
    }

    private func remember(_ job: TranscriptionJob) {
        PendingJobStore.add(
            PendingJob(
                id: job.id,
                audioPath: job.audioURL.path,
                label: job.label,
                recordedAt: job.recordedAt,
                duration: job.duration
            )
        )
    }
}
