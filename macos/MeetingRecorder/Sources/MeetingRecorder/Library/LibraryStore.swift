import Foundation
import Combine

/// The list of saved meetings, loaded through a ``MeetingBackend``.
/// Auto-refreshes when a new transcript is saved (via the `.meetingSaved`
/// notification).
@MainActor
final class LibraryStore: ObservableObject {
    @Published var meetings: [MeetingRecord] = []

    /// Set when a load or delete fails, so the library window can show it.
    /// Cleared by the view once dismissed.
    @Published var errorMessage: String?

    /// Where meetings are stored. Held as the protocol so a remote backend can
    /// replace the on-disk one without this class changing.
    let backend: MeetingBackend

    private var observer: NSObjectProtocol?

    /// Meetings stored as folders on this Mac — the default today.
    convenience init(settings: SettingsStore) {
        self.init(backend: LocalFileMeetingBackend(settings: settings))
    }

    init(backend: MeetingBackend) {
        self.backend = backend
        observer = NotificationCenter.default.addObserver(
            forName: .meetingSaved, object: nil, queue: .main
        ) { [weak self] _ in
            // Small delay so the engine has finished writing metadata.json.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self?.reload()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Rebuild the meeting list from the backend (newest first).
    ///
    /// Stays non-`async` so the existing call sites — `.onAppear`, the toolbar
    /// refresh, the `.meetingSaved` observer — are unchanged.
    func reload() {
        Task { [weak self] in await self?.load() }
    }

    private func load() async {
        do {
            meetings = try await backend.loadAll()
        } catch {
            errorMessage = "Couldn't load meetings: \(error.localizedDescription)"
        }
    }

    /// Delete a meeting, then drop it from the list.
    ///
    /// This list holds *saved* meetings only. Transcriptions still running live
    /// in `TranscriptionCenter.jobs` — a separate array with its own menu UI —
    /// and a `MeetingRecord` cannot exist until the engine has written
    /// `metadata.json` and a reload has picked it up. So there is no in-flight
    /// job to guard against here.
    /// - Returns: `true` if the meeting is gone, so the caller can announce it.
    @discardableResult
    func delete(_ meeting: MeetingRecord) async -> Bool {
        do {
            try await backend.delete(meeting)
        } catch {
            errorMessage = "Couldn't delete “\(meeting.title)”: \(error.localizedDescription)"
            return false
        }
        // Remove the one row rather than rescanning: the backend confirmed the
        // delete, so a full reload would only make the row linger longer.
        meetings.removeAll { $0.id == meeting.id }
        return true
    }

    /// The most recently dated meeting, if any (used by the menu's quick-copy).
    var latest: MeetingRecord? { meetings.first }
}
