import Foundation
import Combine

/// Loads the list of saved meetings from the transcripts directory by scanning
/// each subfolder's `metadata.json`. Auto-refreshes when a new transcript is
/// saved (via the `.meetingSaved` notification).
@MainActor
final class LibraryStore: ObservableObject {
    @Published var meetings: [MeetingRecord] = []

    private let settings: SettingsStore
    private var observer: NSObjectProtocol?

    init(settings: SettingsStore) {
        self.settings = settings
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

    /// The transcripts root, with `~` expanded.
    private var transcriptsDir: URL {
        URL(fileURLWithPath: (settings.transcriptsDir as NSString).expandingTildeInPath)
    }

    /// Rescan the transcripts directory and rebuild the meeting list
    /// (newest first).
    func reload() {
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

        meetings = records
    }

    /// The most recently dated meeting, if any (used by the menu's quick-copy).
    var latest: MeetingRecord? { meetings.first }
}
