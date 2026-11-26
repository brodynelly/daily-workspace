import SwiftUI

/// Notes: the editor for the open note, and vault search as a mode of the same screen (also ⇧⌘F and ⌘K).
/// Backlinks open in the window inspector (`ScreenInspector.backlinks`).
struct NotesView: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var document: NoteDocument

    var body: some View {
        NotesPage()
            .screenTitle(document.url?.deletingPathExtension().lastPathComponent ?? AppSection.notes.title)
            // Opening a note (from search, the sidebar or a command) shows it.
            .onChange(of: document.url) { _, _ in navigation.notesMode = .editor }
    }
}

/// The Notes page column: the header with its mode, recent-note and view toggles, then the editor or search.
struct NotesPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var document: NoteDocument
    @State private var showNoteReview = false

    var body: some View {
        Page(width: .fill, scrolls: false) {
            Group {
                if navigation.notesMode == .search {
                    SearchView()
                } else {
                    editorArea
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .screenToolbar { toolbarActions }
        .sheet(isPresented: $showNoteReview) {
            if let pending = navigation.reviewedAssistantNote {
                VaultNoteReviewSheet(
                    source: .assistant(paths: pending.paths), draft: pending.text,
                    onDraftChange: { updated in
                        navigation.reviewedAssistantNote = AssistantNoteDraft(text: updated, paths: pending.paths)
                    }
                ) {
                    navigation.reviewedAssistantNote = nil
                }
            }
        }
    }

    @ViewBuilder private var toolbarActions: some View {
        SegmentedControl(
            "Notes mode", selection: $navigation.notesMode, options: NotesMode.allCases.map { ($0, $0.title) })
        if navigation.reviewedAssistantNote != nil {
            Button("Review Assistant draft", systemImage: "doc.badge.ellipsis") { showNoteReview = true }
                .help("Review the Assistant's cited draft before saving it")
            Button("Discard draft", systemImage: "xmark.bin") { navigation.reviewedAssistantNote = nil }
                .help("Discard the Assistant's draft without saving")
        }
        Menu {
            Button(AppCommand.openTodayNote.title) { model.openToday() }
            if !preferences.recentNotes.isEmpty {
                Divider()
                ForEach(preferences.recentNotes, id: \.self) { path in
                    Button(NotePath.menuTitle(path)) { model.openNote(path) }
                }
            }
        } label: {
            Label("Recent", systemImage: "clock.arrow.circlepath")
        }
        .help("Open today's note or a recent note")
        .disabled(vaultSession.state == .notConfigured)
        if navigation.notesMode == .editor {
            Toggle(isOn: $preferences.showNotePreview) { Label("Preview", systemImage: "eye") }
                .help("Show a live Markdown preview")
            Toggle(isOn: navigation.inspectorToggle(.backlinks)) { Label("Backlinks", systemImage: "link") }
                .help("Show notes that link to this one")
        }
    }

    @ViewBuilder private var editorArea: some View {
        if case .available = vaultSession.state {
            if document.url == nil {
                noNoteOpen
            } else {
                NoteEditorPane()
            }
        } else {
            VaultStatusView(state: vaultSession.state)
        }
    }

    /// No note is open: say so, offer today's note, and list the recent notes as rows.
    private var noNoteOpen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s6) {
                EmptyState(
                    "No note open", description: "Open today's note, or pick a recent one.",
                    systemImage: "doc.text"
                ) {
                    Button(AppCommand.openTodayNote.title) { model.openToday() }
                        .buttonStyle(.primary)
                }
                if let message = document.message { Callout(message) }
                if !preferences.recentNotes.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s3) {
                        SectionHeading("Recent notes")
                        RecordList(variant: .rows) {
                            ForEach(preferences.recentNotes, id: \.self) { path in
                                NoteRecordRow(path: path) { model.openNote(path) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A note as a record row: its title, then its folder muted and whole on its own line (wrapped, never cut),
/// and an optional excerpt. The whole row opens the note.
struct NoteRecordRow: View {
    let path: String
    var excerpt: String?
    let action: () -> Void

    var body: some View {
        RecordRow(action: action) {
            Text(NotePath.title(path))
                .textRole(.body, lineBox: false)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(NotePath.folder(path) ?? "Vault root")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let excerpt, !excerpt.isEmpty {
                // Prose may clamp to two lines; the path above never does.
                Text(excerpt)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(2)
            }
        }
        .help(path)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the note")
    }
}
