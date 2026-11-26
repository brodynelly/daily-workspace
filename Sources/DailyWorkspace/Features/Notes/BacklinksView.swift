import DailyCore
import SwiftUI

/// The window inspector's Backlinks: the notes that link to the open note, as browser rows (a row opens its note).
/// The vault is read under the exclusion policy (`VaultScope.standard`), so a link from an excluded note (archive,
/// templates, generated automation, raw ingest, `_`-prefixed or hidden paths, nested repositories, generated
/// boards) is never read or listed.
struct BacklinksView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var document: NoteDocument
    @State private var result: BacklinkResult?

    var body: some View {
        List {
            Section {
                rows
            } header: {
                HStack(spacing: Space.s2) {
                    Text("Backlinks")
                    Spacer(minLength: Space.s2)
                    if let result, !result.links.isEmpty {
                        Text("\(result.links.count)").monospacedDigit()
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.surface)
        .task(id: BacklinkKey(root: vaultSession.vault?.root, path: document.relativePath)) { await load() }
    }

    @ViewBuilder private var rows: some View {
        if document.relativePath == nil {
            BrowserStatusRow(tone: .neutral, text: "Open a note to see the notes that link to it.")
        } else if let result {
            if result.links.isEmpty {
                BrowserStatusRow(tone: .neutral, text: "No note links to this one.")
            }
            ForEach(result.links) { note in
                Button {
                    model.openNote(note.path)
                } label: {
                    NoteBrowserRow(
                        title: note.title, detail: NotePath.folder(note.path) ?? "Vault root", path: note.path
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if result.skippedUnreadable > 0 {
                BrowserStatusRow(
                    tone: .attention, text: SearchResultsSection.incompleteText(result.skippedUnreadable))
            }
        } else {
            BrowserStatusRow(tone: .active, text: "Reading the vault…", working: true)
        }
    }

    private func load() async {
        guard case .available(let root) = vaultSession.state, let path = document.relativePath else {
            result = nil
            return
        }
        result = nil
        let found = await Task.detached(priority: .userInitiated) {
            BacklinkResult.read(to: path, root: root, scope: .standard)
        }.value
        guard !Task.isCancelled else { return }
        result = found
    }

    private struct BacklinkKey: Hashable {
        let root: URL?
        let path: String?
    }
}

/// The notes that link to one note, found in the in-scope part of the vault, and how much of it could not be read.
struct BacklinkResult: Equatable, Sendable {
    let links: [IndexedNote]
    /// Folders and notes that could not be listed or read: non-zero means links may be missing.
    let skippedUnreadable: Int

    static func read(to path: String, root: URL, scope: VaultScope) -> BacklinkResult {
        let index = VaultIndex.scan(root: root, scope: scope)
        return BacklinkResult(
            links: VaultIndex.backlinks(to: path, in: index.notes), skippedUnreadable: index.skippedUnreadable)
    }
}
