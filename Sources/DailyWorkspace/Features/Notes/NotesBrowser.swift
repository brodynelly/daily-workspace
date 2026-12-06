import AppKit
import DailyCore
import SwiftUI

/// The note browser beside the editor: the native search field, then a sidebar-style list. Browsing lists Today
/// (today's daily note), Recent notes and Projects (the project notes in `01-projects`); searching (typing, or
/// ⇧⌘F) lists the vault search results instead. Clicking a row opens its note through the model, as every other
/// way of opening a note does; the arrow keys only move the highlight, and Return or a double-click opens the
/// highlighted note (`NoteBrowserItem.action`). Today's note is created only by its Create button or Return,
/// never by a selection. Rows show a note's name; the whole vault-relative path is the row's tooltip and
/// accessibility value, and "Copy path" copies it.
struct NotesBrowser: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var document: NoteDocument
    @EnvironmentObject private var projects: ProjectsStore
    @StateObject private var search = VaultSearchModel(scope: .browse)
    @State private var query = ""
    /// The row the person chose last, so a note listed twice keeps the highlight where they clicked.
    @State private var chosen: String?
    /// The row the arrow keys moved to without opening it; cleared when a note opens.
    @State private var highlighted: String?
    @State private var focusRequest = 0
    @State private var recentExpanded = true
    @State private var projectsExpanded = true
    /// Today's note, resolved from the vault's daily-note settings when the day, the vault or the open note changes
    /// (opening today's note can create it), not on every redraw.
    @State private var today: TodayEntry?

    private var searching: Bool { navigation.notesMode == .search }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Hairline()
            List(selection: selection) {
                if searching {
                    SearchResultsSection(
                        search: search, query: query, results: results, open: { perform($0, .primary) }
                    ) {
                        Task { await search.refresh(root: vaultRoot) }
                    }
                } else {
                    todaySection
                    recentSection
                    projectsSection
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in
                if let item = item(for: ids) { menu(for: item) }
            } primaryAction: { ids in
                if let item = item(for: ids) { perform(item, .primary) }
            }
            .accessibilityLabel(searching ? "Search results" : "Notes")
        }
        .background(Theme.surface)
        .task(id: SearchKey(searching: searching, root: vaultRoot)) {
            guard searching else { return }
            await search.refresh(root: vaultRoot)
        }
        .task { if projects.hubs == nil { await projects.refresh() } }
        .task(id: TodayKey(day: model.today, root: vaultRoot, openNote: document.url)) { today = resolveToday() }
        .onAppear { if searching { focusRequest += 1 } }
        .onChange(of: navigation.notesMode) { _, mode in
            highlighted = nil
            if mode == .search { focusRequest += 1 } else { query = "" }
        }
        .onChange(of: document.url) { _, _ in highlighted = nil }
        .onChange(of: query) { _, text in
            if !text.isEmpty, !searching { navigation.notesMode = .search }
        }
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: Space.s2) {
            SearchField(
                "Search notes", text: $query, focusRequest: focusRequest, onEscape: endSearch,
                onSubmit: openFirstResult
            )
            .accessibilityHint("Searches note names and contents")
            if searching {
                Button("Done", action: endSearch)
                    .buttonStyle(.quiet)
                    .help("Stop searching and show today's, recent and project notes")
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, Space.s3)
        .padding(.top, Space.s3)
        .padding(.bottom, Space.s2)
    }

    private var vaultRoot: URL? { vaultSession.vault?.root }

    private var results: [IndexedNote] {
        guard searching, search.root == vaultRoot else { return [] }
        return search.results(for: query)
    }

    private func endSearch() {
        query = ""
        navigation.notesMode = .editor
    }

    private func openFirstResult() {
        guard let first = results.first else { return }
        perform(NoteBrowserItem(section: .result, path: first.path), .primary)
    }

    // MARK: Browse

    @ViewBuilder private var todaySection: some View {
        if let today {
            Section("Today") {
                switch today {
                case .note(let path, let exists):
                    let item = NoteBrowserItem(section: .today, path: path)
                    HStack(spacing: Space.s2) {
                        NoteBrowserRow(
                            title: NotePath.title(path), detail: exists ? NotePath.folder(path) : "Not created yet",
                            path: path, systemImage: "sun.max",
                            hint: exists ? NoteBrowserRow.openHint : "Creates today's note",
                            open: { perform(item, .primary) }
                        )
                        if !exists {
                            Button("Create") { perform(item, .primary) }
                                .buttonStyle(.workspace(.soft, size: .small))
                                .help("Create today's note at \(path)")
                                .accessibilityLabel("Create today's note")
                        }
                    }
                    .tag(item.id)
                case .unavailable(let reason):
                    BrowserStatusRow(tone: .attention, text: "Today's note can't be found: \(reason)")
                }
            }
        }
    }

    @ViewBuilder private var recentSection: some View {
        if !recentPaths.isEmpty {
            Section("Recent", isExpanded: $recentExpanded) {
                ForEach(recentPaths, id: \.self) { path in
                    let item = NoteBrowserItem(section: .recent, path: path)
                    NoteBrowserRow(
                        title: NotePath.title(path), detail: NotePath.folder(path) ?? "Vault root", path: path,
                        open: { perform(item, .primary) }
                    )
                    .tag(item.id)
                }
            }
        }
    }

    @ViewBuilder private var projectsSection: some View {
        Section("Projects", isExpanded: $projectsExpanded) {
            ForEach(projectHubs) { hub in
                let item = NoteBrowserItem(section: .project, path: hub.path)
                NoteBrowserRow(
                    title: hub.title, path: hub.path, systemImage: "folder", open: { perform(item, .primary) }
                )
                .tag(item.id)
            }
            if let status = ProjectNotesStatus(projects.hubs) {
                BrowserStatusRow(tone: status.tone, text: status.text, working: status.working)
            }
        }
    }

    private enum TodayEntry {
        case note(path: String, exists: Bool)
        case unavailable(String)
    }

    private struct TodayKey: Hashable {
        let day: LocalDay
        let root: URL?
        let openNote: URL?
    }

    private func resolveToday() -> TodayEntry {
        do {
            let path = try model.resolveDailyNote(for: Date()).path
            let exists = (try? vaultSession.vault?.resolve(relativePath: path)).map {
                FileManager.default.fileExists(atPath: $0.path)
            }
            return .note(path: path, exists: exists ?? false)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    /// Recent notes, without today's note (it has its own section).
    private var recentPaths: [String] {
        guard case .note(let todayPath, _)? = today else { return preferences.recentNotes }
        return preferences.recentNotes.filter { $0 != todayPath }
    }

    private var projectHubs: [ProjectHub] { projects.hubs?.value ?? [] }

    // MARK: Selection

    /// Every row that can be chosen, in list order.
    private var items: [NoteBrowserItem] {
        if searching { return results.map { NoteBrowserItem(section: .result, path: $0.path) } }
        var items: [NoteBrowserItem] = []
        if case .note(let path, _)? = today { items.append(NoteBrowserItem(section: .today, path: path)) }
        items += recentPaths.map { NoteBrowserItem(section: .recent, path: $0) }
        items += projectHubs.map { NoteBrowserItem(section: .project, path: $0.path) }
        return items
    }

    /// The highlighted row: where the arrow keys moved it, else the row of the open note. A click opens the row's
    /// note; a key press (the arrow keys, type-select) only moves the highlight.
    private var selection: Binding<String?> {
        Binding {
            if let highlighted, items.contains(where: { $0.id == highlighted }) { return highlighted }
            return NoteBrowserItem.selection(chosen: chosen, openPath: document.relativePath, in: items)
        } set: { id in
            guard let id, let item = items.first(where: { $0.id == id }) else { return }
            perform(item, NSApp.currentEvent?.type == .keyDown ? .browse : .select)
        }
    }

    private var todayExists: Bool {
        if case .note(_, let exists)? = today { return exists }
        return false
    }

    private func item(for ids: Set<String>) -> NoteBrowserItem? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return items.first { $0.id == id }
    }

    private func perform(_ item: NoteBrowserItem, _ gesture: NoteBrowserItem.Gesture) {
        let action = item.action(gesture, todayExists: todayExists)
        if action == .highlight {
            highlighted = item.id
        } else {
            highlighted = nil
            chosen = item.id
            action.perform(on: model)
        }
    }

    /// A row's context menu: open it (creating today's note when it is missing), and copy its whole path.
    @ViewBuilder private func menu(for item: NoteBrowserItem) -> some View {
        Button(item.section == .today && !todayExists ? "Create today's note" : "Open") { perform(item, .primary) }
        Button("Copy path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.path, forType: .string)
        }
    }

    private struct SearchKey: Hashable {
        let searching: Bool
        let root: URL?
    }
}

/// What the Projects section says besides its rows: still reading, why the project notes could not be read (an
/// inaccessible folder is never shown as "no projects"), or that there are none.
struct ProjectNotesStatus: Equatable {
    let tone: Tone
    let text: String
    var working = false

    /// Nil when the hubs were read completely and there is at least one.
    init?(_ hubs: SourceObservation<[ProjectHub]>?) {
        guard let hubs else {
            self.init(tone: .active, text: "Reading project notes…", working: true)
            return
        }
        let stale = !hubs.state.isReadable && !hubs.value.isEmpty
        let suffix = stale ? " Showing the last read." : ""
        switch hubs.state {
        case .populated:
            return nil
        case .empty:
            self.init(tone: .neutral, text: "No project notes in \(ProjectHubReader.projectsFolder)")
        case .partial:
            self.init(tone: .attention, text: "Some project notes could not be read.")
        case .unavailable(let reason):
            self.init(tone: .interrupted, text: "Project notes unavailable: \(reason)." + suffix)
        case .unauthorized:
            self.init(
                tone: .attention,
                text: "The app can't read \(ProjectHubReader.projectsFolder). Choose the vault again in Settings."
                    + suffix)
        case .refused(let reason):
            self.init(tone: .attention, text: "Project notes not read: \(reason)." + suffix)
        case .uninitialized:
            self.init(tone: .neutral, text: "Project notes are not set up." + suffix)
        case .unsupported:
            self.init(tone: .neutral, text: "Project notes are not supported here.")
        }
    }

    init(tone: Tone, text: String, working: Bool = false) {
        self.tone = tone
        self.text = text
        self.working = working
    }
}

/// A note in the browser: its name, then a quiet detail (its folder, whole, wrapping rather than cut) and an
/// optional excerpt. The whole path is the tooltip and the accessibility value.
struct NoteBrowserRow: View {
    let title: String
    var detail: String?
    var excerpt: String?
    let path: String
    var systemImage = "doc.text"
    /// What VoiceOver's default action does, said as the row's hint; a row whose action creates the note says so.
    var hint = Self.openHint
    /// VoiceOver's default action on the row: open its note (or, for a missing today's note, create it).
    var open: () -> Void = {}

    static let openHint = "Opens the note"

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let excerpt, !excerpt.isEmpty {
                    Text(excerpt)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkBody)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Space.s1)
        } icon: {
            Image(systemName: systemImage)
                .iconRole(.inline)
                .foregroundStyle(Theme.inkMuted)
        }
        .help(path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, excerpt].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(path)
        .accessibilityHint(hint)
        .accessibilityAction(.default) { open() }
    }
}

/// A quiet line in the browser list that is not a note: a source's state (tone mark and words) or progress.
struct BrowserStatusRow: View {
    let tone: Tone
    let text: String
    var working = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            if working {
                ProgressView().controlSize(.mini)
            } else {
                ToneMark(tone: tone)
            }
            Text(text)
                .font(TextRole.caption.font)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
