import DailyCore
import SwiftUI

/// Inspector listing notes that link to the open note, as record rows. Only in-scope notes are read
/// (SYSTEM-INVENTORY §8.5), and a result for a note that is no longer open is discarded.
struct BacklinksView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var document: NoteDocument
    @State private var links: [IndexedNote] = []
    @State private var loading = false
    @State private var partial: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                SectionHeading("Backlinks", description: "Notes that link to this one.")
                if let partial { ReasonNote(partial, tone: .attention) }
                // An incomplete scan never claims there are no incoming links.
                if links.isEmpty && !loading && partial == nil {
                    EmptyState("No incoming links", boxed: true)
                }
                RecordList(variant: .rows) {
                    ForEach(links) { note in
                        NoteRecordRow(path: note.path) { model.openNote(note.path) }
                    }
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.surface)
        .task(id: document.url) {
            guard case .available(let root) = vaultSession.state, let path = document.relativePath else {
                links = []
                partial = nil
                loading = false
                return
            }
            links = []
            partial = nil
            loading = true
            let found = await Task.detached(priority: .utility) { () -> (notes: [IndexedNote], isComplete: Bool) in
                let index = VaultIndex.scan(root: root, scope: .standard)
                return (VaultIndex.backlinks(to: path, in: index.notes), index.isComplete)
            }.value
            guard !Task.isCancelled, document.relativePath == path else { return }
            links = found.notes
            partial = found.isComplete ? nil : "Some notes could not be read, so backlinks may be incomplete."
            loading = false
        }
    }
}
