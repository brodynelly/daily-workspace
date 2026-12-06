import DailyCore
import SwiftUI

/// The note browser while searching: every in-scope note for an empty query ("All notes"), else the notes whose
/// name or text holds every word typed. Each row is the note's name, its folder and a line of its text. The
/// header carries the count; a vault that could only be read in part says so instead of looking complete.
struct SearchResultsSection: View {
    @ObservedObject var search: VaultSearchModel
    @EnvironmentObject private var vaultSession: VaultSession
    let query: String
    let results: [IndexedNote]
    /// Opens a result (VoiceOver's default action on its row).
    let open: (NoteBrowserItem) -> Void
    let rescan: () -> Void

    var body: some View {
        Section {
            if let status = Self.vaultStatus(vaultSession.state) {
                BrowserStatusRow(tone: status.tone, text: status.text)
            } else if let index = search.index, search.root == vaultSession.vault?.root {
                let status = Self.status(
                    notes: index.notes.count, results: results.count, query: query,
                    skipped: index.skippedCount)
                if let status, results.isEmpty { BrowserStatusRow(tone: status.tone, text: status.text) }
                ForEach(results) { note in
                    let item = NoteBrowserItem(section: .result, path: note.path)
                    NoteBrowserRow(
                        title: note.title, detail: NotePath.folder(note.path) ?? "Vault root",
                        excerpt: SearchExcerpt.make(text: note.text, query: query), path: note.path,
                        open: { open(item) }
                    )
                    .tag(item.id)
                }
                if let status, !results.isEmpty { BrowserStatusRow(tone: status.tone, text: status.text) }
            } else {
                BrowserStatusRow(tone: .active, text: "Reading the vault…", working: true)
            }
        } header: {
            header
        }
    }

    private var header: some View {
        HStack(spacing: Space.s2) {
            Text(query.isEmpty ? "All notes" : "Results")
                .textRole(.overline, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            Spacer(minLength: Space.s2)
            if let index = search.index, search.root == vaultSession.vault?.root, !index.notes.isEmpty {
                Text(countText(total: index.notes.count))
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .monospacedDigit()
            }
            if search.isScanning && search.index != nil {
                ProgressView().controlSize(.mini)
            } else {
                RowIconButton(symbol: "arrow.clockwise", label: "Search the vault again", action: rescan)
                    .disabled(search.isScanning || vaultSession.vault == nil)
                    .help("Read the vault again after changes made outside the app")
            }
        }
    }

    private func countText(total: Int) -> String {
        query.isEmpty ? "\(total)" : "\(results.count) of \(total)"
    }

    static func vaultStatus(_ state: VaultSession.State) -> (tone: Tone, text: String)? {
        if case .available = state { return nil }
        return (state.statusTone, state.statusDetail)
    }

    nonisolated static func incompleteText(_ count: Int) -> String {
        "\(skippedText(count)), so results may be missing notes."
    }

    /// The one status line beside the results, or nil when the read was complete and found something. An
    /// incomplete read never reads as "no notes" or "no match": it says how much could not be read.
    /// - Parameter skipped: folders and notes skipped during the read (0 for a complete read).
    static func status(notes: Int, results: Int, query: String, skipped: Int) -> (tone: Tone, text: String)? {
        switch (skipped > 0, notes > 0, results > 0) {
        case (false, false, _):
            return (.neutral, "The vault has no Markdown notes to search.")
        case (false, true, false):
            return (.neutral, "No notes match “\(query)”.")
        case (false, true, true):
            return nil
        case (true, false, _):
            return (.attention, "\(skippedText(skipped)), so no notes could be searched.")
        case (true, true, false):
            return (.attention, "Nothing found, but \(skippedText(skipped)), so matches may be missing.")
        case (true, true, true):
            return (.attention, incompleteText(skipped))
        }
    }

    nonisolated private static func skippedText(_ count: Int) -> String {
        count == 1 ? "1 folder or note was skipped" : "\(count) folders or notes were skipped"
    }
}
