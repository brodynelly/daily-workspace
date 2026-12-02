import DailyCore
import SwiftUI

/// Vault search: note names and contents. Shown as the Search mode of Notes; reachable from ⌘K and ⇧⌘F.
/// Results are record rows: the title, the folder muted and whole, and a two-line excerpt.
/// The index honours the vault exclusion policy (SYSTEM-INVENTORY §8.5); matching runs off the main actor,
/// debounced while typing, and a result for an older query or vault is never shown.
struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var vaultSession: VaultSession
    @State private var query = ""
    @State private var notes: [IndexedNote] = []
    @State private var loading = false
    @State private var scanned = false
    @State private var results: [IndexedNote] = []
    /// Bumped whenever `notes` is replaced, so the search task reruns over the new index.
    @State private var generation = 0
    /// Set when part of the vault could not be read, so results may be incomplete.
    @State private var partial: String?

    private var vaultRoot: URL? {
        if case .available(let root) = vaultSession.state { root } else { nil }
    }

    var body: some View {
        Group {
            if case .available = vaultSession.state {
                VStack(alignment: .leading, spacing: Space.s3) {
                    HStack(spacing: Space.s2) {
                        SearchField("Search note names and contents", text: $query)
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                            .buttonStyle(.quiet)
                            .help("Rescan the vault after external changes")
                            .disabled(loading)
                        if loading { ProgressView().controlSize(.small) }
                    }
                    if let partial { ReasonNote(partial, tone: .attention) }
                    if scanned && !notes.isEmpty {
                        Text(countLine)
                            .textRole(.caption, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                            .monospacedDigit()
                    }
                    resultList
                }
            } else {
                VaultStatusView(state: vaultSession.state)
            }
        }
        .task(id: vaultRoot) {
            notes = []
            results = []
            scanned = false
            await refresh()
        }
        .task(id: SearchKey(root: vaultRoot, query: query, generation: generation)) { await search() }
    }

    private var countLine: String {
        let shown = results.count
        return query.isEmpty ? "\(notes.count) notes" : "\(shown) of \(notes.count) notes match"
    }

    /// Lazy rows: a vault can hold thousands of notes.
    @ViewBuilder private var resultList: some View {
        // An incomplete scan never claims "no notes" or "no match": the partial notice says why instead.
        if !loading && scanned && partial == nil && (notes.isEmpty || results.isEmpty) {
            emptyState
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(results) { note in
                        NoteRecordRow(path: note.path, excerpt: excerpt(note)) {
                            navigation.notesMode = .editor
                            model.openNote(note.path)
                        }
                    }
                }
                .environment(\.recordListVariant, .rows)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if notes.isEmpty {
            EmptyState(
                "No Markdown notes", description: "The vault has no visible .md files. Refresh after adding notes.",
                systemImage: "doc.text.magnifyingglass", boxed: true)
        } else {
            EmptyState(
                "No notes match", description: "Nothing in the vault contains “\(query)”.",
                systemImage: "magnifyingglass", boxed: true)
        }
    }

    private func excerpt(_ note: IndexedNote) -> String {
        String(note.text.prefix(400)).replacingOccurrences(of: "\n", with: " ")
    }

    private func refresh() async {
        guard let root = vaultRoot else { return }
        loading = true
        let terms = query
        // Match the current query in the same pass, so the list never flashes empty between scan and search.
        let (index, matches) = await Task.detached(priority: .userInitiated) {
            let index = VaultIndex.scan(root: root, scope: .standard)
            return (index, VaultIndex.search(terms, in: index.notes))
        }.value
        // The vault may have changed while scanning; a newer `.task(id:)` run owns the new one.
        guard vaultRoot == root else { return }
        notes = index.notes
        if query == terms { results = matches }
        generation += 1
        partial = index.isComplete ? nil : "Some notes could not be read, so results may be incomplete."
        loading = false
        scanned = true
    }

    /// Match `query` against the current index. Typing is debounced; a superseded run is cancelled by SwiftUI.
    private func search() async {
        if !query.isEmpty {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
        }
        let root = vaultRoot
        let snapshot = notes
        let terms = query
        let found = await Task.detached(priority: .userInitiated) { VaultIndex.search(terms, in: snapshot) }.value
        guard !Task.isCancelled, vaultRoot == root else { return }
        results = found
    }
}

/// Identity of one search: rerun, and cancel the old run, when the vault, the query or the index changes.
private struct SearchKey: Equatable {
    let root: URL?
    let query: String
    let generation: Int
}
