import SwiftUI

/// Notes: the note browser (Today, Recent, Projects, or search results) beside the editor for the open note. The
/// open note's name is the window title. Search is a mode of the browser (typing in its field, ⇧⌘F or ⌘K).
/// Backlinks open in the window inspector (`ScreenInspector.backlinks`).
struct NotesView: View {
    @EnvironmentObject private var document: NoteDocument

    var body: some View {
        NotesPage()
            .screenTitle(document.url?.deletingPathExtension().lastPathComponent ?? AppSection.notes.title)
    }
}

/// The Notes page: the browser column (hidden by default in a narrow window, and by the Note list toggle), a
/// hairline, then the editor filling the rest of the width and height. Without a usable vault, the vault's state.
struct NotesPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var document: NoteDocument
    @State private var showNoteReview = false
    /// The person's choice from the Note list toggle; nil follows the page width.
    @State private var browserChoice: Bool?
    @State private var pageWidth: CGFloat = 0

    private var vaultAvailable: Bool {
        if case .available = vaultSession.state { return true }
        return false
    }

    private var showsBrowser: Bool {
        NotesLayout.showsBrowser(
            pageWidth: pageWidth, choice: browserChoice, searching: navigation.notesMode == .search,
            previewShown: preferences.showNotePreview && document.url != nil)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                GeometryReader { Color.clear.preference(key: NotesPageWidthKey.self, value: $0.size.width) }
            }
            .onPreferenceChange(NotesPageWidthKey.self) { pageWidth = $0 }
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

    @ViewBuilder private var content: some View {
        if vaultAvailable {
            HStack(spacing: 0) {
                if showsBrowser {
                    NotesBrowser()
                        .frame(width: NotesLayout.browserWidth)
                        .frame(maxHeight: .infinity)
                    VerticalHairline()
                }
                editorArea
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            Page(width: .fill, scrolls: false) {
                VaultStatusView(state: vaultSession.state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    @ViewBuilder private var toolbarActions: some View {
        if vaultAvailable {
            Toggle(isOn: browserShown) { Label("Note list", systemImage: "list.bullet") }
                .help("Show or hide the note list")
        }
        if navigation.reviewedAssistantNote != nil {
            Button("Review Assistant draft", systemImage: "doc.badge.ellipsis") { showNoteReview = true }
                .help("Review the Assistant's cited draft before saving it")
            Button("Discard draft", systemImage: "xmark.bin") { navigation.reviewedAssistantNote = nil }
                .help("Discard the Assistant's draft without saving")
        }
        // Preview and Backlinks apply to an open note; hidden, not disabled, without one. Backlinks stays while its
        // inspector is open, so it can always be closed the way it was opened.
        if vaultAvailable, noteOpen {
            Toggle(isOn: $preferences.showNotePreview) { Label("Preview", systemImage: "eye") }
                .help("Show or hide a live Markdown preview")
        }
        if vaultAvailable, noteOpen || navigation.screenInspector == .backlinks {
            Toggle(isOn: navigation.inspectorToggle(.backlinks)) { Label("Backlinks", systemImage: "link") }
                .help("Show or hide the notes that link to this one")
        }
    }

    private var noteOpen: Bool { document.url != nil }

    private var openTodayHelp: String {
        let title = "Open today's note, creating it if it doesn't exist yet"
        let keys = AppCommand.openTodayNote.configuredLabel(using: preferences)
        return keys.isEmpty ? title : "\(title) (\(keys))"
    }

    /// Hiding the list while searching ends the search: its results live in the list.
    private var browserShown: Binding<Bool> {
        Binding {
            showsBrowser
        } set: { shown in
            browserChoice = shown
            if !shown, navigation.notesMode == .search { navigation.notesMode = .editor }
        }
    }

    @ViewBuilder private var editorArea: some View {
        if document.url == nil {
            noNoteOpen
        } else {
            NoteEditorPane(
                splitPreview: NotesLayout.showsSplitPreview(pageWidth: pageWidth, browserShown: showsBrowser))
        }
    }

    /// No note is open: the reason a note did not open, if any, then the way to today's note.
    private var noNoteOpen: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            if let message = document.message { ReasonNote(message, tone: .neutral) }
            EmptyState(
                "No note open", description: "Open today's note, or choose a note from the list.",
                systemImage: "doc.text"
            ) {
                // An explicit, labelled control: it creates today's note when it is missing.
                Button("Open today's note") { model.openToday() }
                    .buttonStyle(.primary)
                    .help(openTodayHelp)
            }
        }
        .frame(maxWidth: Metrics.readingWidth, alignment: .leading)
        .padding(Metrics.pagePadding)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// The Notes page's width, for showing the browser only where the editor keeps its room.
private struct NotesPageWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
