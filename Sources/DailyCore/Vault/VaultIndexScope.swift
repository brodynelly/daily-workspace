import Foundation

/// An index built under the exclusion policy, with what was left out.
public struct ScopedVaultIndex: Sendable {
    public let notes: [IndexedNote]
    public let traversal: VaultTraversal
    /// Listed files that could not be read as UTF-8 text.
    public let unreadableNotes: [String]
    /// Listed files over the size limit, which were not read.
    public let oversizedNotes: [String]

    /// Folders and files that could not be listed or read.
    public var skippedUnreadable: Int { traversal.skippedUnreadable + unreadableNotes.count }
    /// In-scope entries omitted by read failures or the size limit. Intentional scope exclusions do not count.
    public var skippedCount: Int { skippedUnreadable + oversizedNotes.count }
    public var isComplete: Bool { skippedCount == 0 }
}

extension VaultIndex {
    /// The notes under `root` that `scope` leaves in scope, read as UTF-8 text, with what was skipped. The scope is
    /// applied before any content is read; hidden folders and symbolic links are never traversed.
    public static func scan(root: URL, scope: VaultScope, maxFileSize: Int = 2_000_000) -> ScopedVaultIndex {
        let traversal = scope.traverse(root: root)
        var notes: [IndexedNote] = []
        var unreadable: [String] = []
        var oversized: [String] = []
        for file in traversal.files {
            if let size = file.size, size > maxFileSize {
                oversized.append(file.path)
            } else if let data = try? Data(contentsOf: file.url), let text = String(data: data, encoding: .utf8) {
                notes.append(IndexedNote(path: file.path, text: text))
            } else {
                unreadable.append(file.path)
            }
        }
        return ScopedVaultIndex(
            notes: notes, traversal: traversal, unreadableNotes: unreadable, oversizedNotes: oversized)
    }
}
