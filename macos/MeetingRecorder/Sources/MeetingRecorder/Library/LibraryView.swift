import SwiftUI
import AppKit

/// The "Meetings" browser window: a searchable master list of meetings on the
/// left and a summary/metadata detail pane on the right.
struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @State private var selection: MeetingRecord.ID?
    @State private var search = ""
    /// The meeting the confirmation dialog is currently asking about.
    @State private var pendingDelete: MeetingRecord?

    private var filtered: [MeetingRecord] {
        guard !search.isEmpty else { return library.meetings }
        let q = search.lowercased()
        return library.meetings.filter {
            $0.title.lowercased().contains(q) || $0.date.contains(q)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $selection) { meeting in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(meeting.title).lineLimit(1)
                        if meeting.isSummarized {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(subtitle(meeting))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tag(meeting.id)
                .contextMenu {
                    // Ellipsis: this opens a confirmation rather than acting.
                    Button("Delete…", role: .destructive) { pendingDelete = meeting }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search meetings")
            .frame(minWidth: 240)
            // The standard macOS list idiom — Delete on the selected row.
            .onDeleteCommand {
                guard let id = selection,
                      let meeting = library.meetings.first(where: { $0.id == id })
                else { return }
                pendingDelete = meeting
            }
        } detail: {
            if let id = selection, let meeting = library.meetings.first(where: { $0.id == id }) {
                MeetingDetailView(meeting: meeting) { pendingDelete = meeting }
            } else {
                ContentUnavailableView("Select a meeting", systemImage: "doc.text",
                                       description: Text("Pick a meeting to see its summary, metadata, and paths."))
            }
        }
        .navigationTitle("Meetings")
        .toolbar {
            Button {
                library.reload()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
        .onAppear { library.reload() }
        // `presenting:` hands the meeting to the button closure, so the action
        // can't read a `pendingDelete` that dismissal has already cleared.
        .confirmationDialog(
            deleteTitle,
            isPresented: isDeletePresented,
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { meeting in
            Button(library.backend.deleteVerb, role: .destructive) { performDelete(meeting) }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text(library.backend.deleteConsequence)
        }
        // The message is the whole statement, so it doubles as the alert title
        // rather than being repeated under a generic "Error".
        .alert(library.errorMessage ?? "", isPresented: isErrorPresented) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        }
        .frame(minWidth: 680, minHeight: 440)
    }

    private var deleteTitle: String {
        pendingDelete.map { "Delete “\($0.title)”?" } ?? "Delete meeting?"
    }

    private var isDeletePresented: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var isErrorPresented: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { if !$0 { library.errorMessage = nil } }
        )
    }

    private func performDelete(_ meeting: MeetingRecord) {
        pendingDelete = nil

        // Hand the selection to a neighbouring row rather than dropping it.
        // Clearing it would leave keyboard and VoiceOver focus with nowhere to
        // go, and they'd be dumped back at the top of the window; this keeps
        // the user's place in the list.
        if selection == meeting.id {
            selection = neighbour(of: meeting)?.id
        }

        Task {
            guard await library.delete(meeting) else { return }
            // A row quietly disappearing is invisible to a screen reader, so
            // say what happened.
            AccessibilityNotification.Announcement(
                "\(meeting.title) \(library.backend.deletePastTense)"
            ).post()
        }
    }

    /// The row that should take over the selection: the one below, else the one
    /// above, else nothing left to select.
    private func neighbour(of meeting: MeetingRecord) -> MeetingRecord? {
        let rows = filtered
        guard let i = rows.firstIndex(where: { $0.id == meeting.id }) else { return nil }
        if rows.indices.contains(i + 1) { return rows[i + 1] }
        if rows.indices.contains(i - 1) { return rows[i - 1] }
        return nil
    }

    private func subtitle(_ m: MeetingRecord) -> String {
        var parts = [m.date]
        if !m.durationHuman.isEmpty { parts.append(m.durationHuman) }
        return parts.joined(separator: " · ")
    }
}

/// The detail pane: header, path actions, and the AI summary (or a hint).
struct MeetingDetailView: View {
    let meeting: MeetingRecord
    /// Asks the library to start the delete flow. The confirmation and the
    /// selection live in `LibraryView`, so this view stays a plain reader.
    let onDelete: () -> Void
    @State private var copiedLabel: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text(meeting.title)
                        .font(.title2).bold()
                        .textSelection(.enabled)
                    Text(metaLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Path actions
                HStack(spacing: 8) {
                    Button {
                        copy(meeting.folderURL.path, label: "folder")
                    } label: { Label("Copy folder path", systemImage: "folder") }

                    Button {
                        copy(meeting.transcriptURL.path, label: "transcript.md")
                    } label: { Label("Copy transcript.md path", systemImage: "doc.text") }

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([meeting.folderURL])
                    } label: { Label("Reveal", systemImage: "magnifyingglass") }

                    Button {
                        NSWorkspace.shared.open(meeting.transcriptURL)
                    } label: { Label("Open transcript", systemImage: "arrow.up.forward.app") }

                    // Held apart from the everyday actions above: most accidental
                    // deletes are mis-clicks on a neighbouring button, which a
                    // confirmation dialog is too late to catch.
                    Spacer(minLength: 24)

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .help("Move this meeting to the Trash")
                    .accessibilityLabel("Delete \(meeting.title)")
                }
                .buttonStyle(.bordered)

                if let copiedLabel {
                    Text("Copied \(copiedLabel) path to clipboard")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                // Selectable folder path
                Text(meeting.folderURL.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Divider()

                // Summary or hint
                if let s = meeting.summary, let text = s.text, !text.isEmpty {
                    section("Summary") {
                        Text(text).textSelection(.enabled)
                    }
                    bulletSection("Topics", s.topics)
                    bulletSection("Decisions", s.decisions)
                    bulletSection("Action items", s.actionItems)
                } else {
                    Text("No AI summary. Turn on \"Generate summary\" in Settings and re-record to get a summary, topics, decisions, and action items.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var metaLine: String {
        var parts = [meeting.date]
        if !meeting.durationHuman.isEmpty { parts.append(meeting.durationHuman) }
        if !meeting.language.isEmpty { parts.append(meeting.language) }
        parts.append("\(meeting.wordCount) words")
        if !meeting.model.isEmpty { parts.append(meeting.model) }
        return parts.joined(separator: " · ")
    }

    private func copy(_ value: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        copiedLabel = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if copiedLabel == label { copiedLabel = nil }
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }

    @ViewBuilder
    private func bulletSection(_ title: String, _ items: [String]?) -> some View {
        if let items, !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                ForEach(items, id: \.self) { item in
                    Text("• \(item)").textSelection(.enabled)
                }
            }
        }
    }
}
