import DailyCore
import Foundation

// Recovery rules for waiting changes after a quit: which side of a change its note is on, by hash, and the
// journal's `applied` line for it. The journal holds paths and hashes only; nothing here reads or logs note text
// beyond hashing it.
extension VaultChanges {
    /// Where a note stands against a waiting change.
    enum NoteState: Equatable {
        /// Still the text the change was computed against (for a new note: no file).
        case before
        /// Already the text the change writes.
        case after
        /// Neither: someone else changed it. A person decides.
        case neither
    }

    static let recoveryReason =
        "The note now holds neither the text this change was made against nor the text it writes, so it was left "
        + "as it is. Open the note to compare, then reject this change, or put the note back and check again."

    /// Which side of `change` the note at `allowed` is on, compared by SHA-256 of its UTF-8 bytes. Throws when the
    /// note can't be read.
    static func noteState(of change: VaultChange, at allowed: VaultReadPolicy.Allowed, in vault: NoteVault) throws
        -> NoteState
    {
        let hash =
            try vault.exists(allowed.url) ? RestartLedger.sha256(of: Data(vault.load(allowed.url).text.utf8)) : nil
        // Before first: a merge that undid itself (`after` equal to `before`) was never approved, so it keeps waiting.
        if hash == change.beforeHash { return .before }
        if hash == change.afterHash { return .after }
        return .neither
    }

    static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }
}

extension VaultChangeStore {
    /// The journal's last `applied` line for `change` as it is now (same after hash), if any. A journal that can't
    /// be read, or a torn or unreadable line, counts as no line.
    func appliedEntry(for change: VaultChange) -> VaultJournalEntry? {
        guard let data = try? PrivateFile.read(journalURL) else { return nil }
        let decoder = PrivateFile.decoder()
        return data.split(separator: 0x0A).reversed().lazy
            .compactMap { try? decoder.decode(VaultJournalEntry.self, from: Data($0)) }
            .first { $0.changeID == change.id && $0.event == .applied && $0.afterHash == change.afterHash }
    }
}
