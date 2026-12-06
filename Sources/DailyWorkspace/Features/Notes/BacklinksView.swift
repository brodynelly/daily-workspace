import DailyCore
import SwiftUI

/// The window inspector's Backlinks: the notes that link to the open note, as browser rows (a row opens its note).
/// The vault is read under `VaultScope.browse`, so links from archive, templates, generated automation, raw ingest,
/// `_`-prefixed notes and generated boards are listed too; hidden paths, nested repositories and symbolic links are
/// never read.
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
                // The count follows the title, as Open Loops' section counts do, clear of the window edge.
                HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                    Text("Backlinks")
                        .textRole(.overline, lineBox: false)
                    if let result, !result.links.isEmpty {
                        Text("\(result.links.count)")
                            .textRole(.caption, lineBox: false)
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(Theme.inkMuted)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(headerLabel)
                .accessibilityAddTraits(.isHeader)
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
            if result.links.isEmpty, result.skippedCount == 0 {
                BrowserStatusRow(tone: .neutral, text: "No note links to this one.")
            }
            ForEach(result.links) { note in
                BacklinkNoteButton(note: note) { model.openNote(note.path) }
            }
            if result.skippedCount > 0 {
                BrowserStatusRow(tone: .attention, text: result.incompleteText)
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
            BacklinkResult.read(to: path, root: root, scope: .browse)
        }.value
        guard !Task.isCancelled else { return }
        result = found
    }

    private var headerLabel: String {
        guard let result, !result.links.isEmpty else { return "Backlinks" }
        return result.links.count == 1 ? "Backlinks, 1 note" : "Backlinks, \(result.links.count) notes"
    }

    private struct BacklinkKey: Hashable {
        let root: URL?
        let path: String?
    }
}

private struct BacklinkNoteButton: View {
    let note: IndexedNote
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            NoteBrowserRow(
                title: note.title, detail: NotePath.folder(note.path) ?? "Vault root", path: note.path, open: action
            )
            .padding(.horizontal, Space.s2)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(hovered ? Theme.softFill : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }
}

/// The notes that link to one note, found in the in-scope part of the vault, and how much of it could not be read.
struct BacklinkResult: Equatable, Sendable {
    let links: [IndexedNote]
    let skippedUnreadable: Int
    let skippedOversized: Int

    init(links: [IndexedNote], skippedUnreadable: Int, skippedOversized: Int = 0) {
        self.links = links
        self.skippedUnreadable = skippedUnreadable
        self.skippedOversized = skippedOversized
    }

    var skippedCount: Int { skippedUnreadable + skippedOversized }

    /// What an incomplete read says: that links may be missing, or, when it found none, that the notes could not
    /// all be read (never "no links").
    var incompleteText: String {
        guard links.isEmpty else { return SearchResultsSection.incompleteText(skippedCount) }
        if skippedOversized > 0 {
            let skipped = skippedCount
            let things = skipped == 1 ? "1 folder or note was skipped" : "\(skipped) folders or notes were skipped"
            return "No links found, but \(things), so a note that links here may be missing."
        }
        let things = skippedUnreadable == 1 ? "1 folder or note" : "\(skippedUnreadable) folders or notes"
        return "No links found, but \(things) could not be read, so a note that links here may be missing."
    }

    static func read(to path: String, root: URL, scope: VaultScope) -> BacklinkResult {
        let index = VaultIndex.scan(root: root, scope: scope)
        return BacklinkResult(
            links: VaultIndex.backlinks(to: path, in: index.notes), skippedUnreadable: index.skippedUnreadable,
            skippedOversized: index.oversizedNotes.count)
    }
}
