import DailyCore
import SwiftUI

/// The note browser while searching: every in-scope note for an empty query ("All notes"), else the notes whose
/// name or text holds every word typed. Each row is the note's name, its folder and a line of its text. The
/// header carries the count; a vault that could only be read in part says so instead of looking complete.
struct SearchResultsSection: View {
    @ObservedObject var search: VaultSearchModel
    let query: String
    let results: [IndexedNote]
    let rescan: () -> Void

    var body: some View {
        Section {
            if let index = search.index {
                if index.notes.isEmpty {
                    BrowserStatusRow(tone: .neutral, text: "The vault has no Markdown notes to search.")
                } else if results.isEmpty {
                    BrowserStatusRow(tone: .neutral, text: "No notes match “\(query)”.")
                }
                ForEach(results) { note in
                    NoteBrowserRow(
                        title: note.title, detail: NotePath.folder(note.path) ?? "Vault root",
                        excerpt: SearchExcerpt.make(text: note.text, query: query), path: note.path
                    )
                    .tag(NoteBrowserItem(section: .result, path: note.path).id)
                }
                if !index.isComplete {
                    BrowserStatusRow(tone: .attention, text: Self.incompleteText(index.skippedUnreadable))
                }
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
            Spacer(minLength: Space.s2)
            if let index = search.index, !index.notes.isEmpty {
                Text(countText(total: index.notes.count))
                    .monospacedDigit()
            }
            if search.isScanning && search.index != nil {
                ProgressView().controlSize(.mini)
            } else {
                Button(action: rescan) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(search.isScanning)
                .help("Read the vault again after changes made outside the app")
                .accessibilityLabel("Search the vault again")
            }
        }
    }

    private func countText(total: Int) -> String {
        query.isEmpty ? "\(total)" : "\(results.count) of \(total)"
    }

    static func incompleteText(_ count: Int) -> String {
        let things = count == 1 ? "1 folder or note" : "\(count) folders or notes"
        return "\(things) could not be read, so results may be missing notes."
    }
}
