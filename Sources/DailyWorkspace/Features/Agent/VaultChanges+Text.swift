import DailyCore
import Foundation

// Text rules for vault changes: insertions under a heading (how `capture` and `add_under_heading` add lines
// without changing existing text), link and embed detection for the approval policy, and exact byte equality.
extension VaultChanges {
    /// `block` under `heading` in `note` (true), or at the end, after a new heading line when one was named but
    /// is missing (false). Existing text is never changed.
    static func insert(_ block: String, under heading: String?, in note: String, path: String) throws
        -> (inserted: Bool, text: String)
    {
        guard let heading, !NoteSections.displayTitle(heading).isEmpty else {
            return (false, NoteVault.appending(block, to: note))
        }
        do {
            return (true, try NoteSections.inserting(block, under: heading, in: note))
        } catch NoteSections.Failure.ambiguous(let count) {
            throw ToolFailure("\(path) has \(count) headings named \(heading). Use edit_note with exact text instead.")
        } catch {
            let eol = note.contains("\r\n") ? "\r\n" : "\n"
            let ended = NoteVault.appending("", to: note)
            let gap = ended.isEmpty || ended.hasSuffix(eol + eol) || ended == eol ? "" : eol
            return (false, ended + gap + NoteSections.headingLine(heading) + eol + block)
        }
    }

    /// The kind a pending change has after another change to the same note is folded into it.
    static func mergedKind(_ pending: VaultChange.Kind, _ next: VaultChange.Kind) -> VaultChange.Kind {
        if pending == .create { return .create }
        if pending == .edit || next == .edit { return .edit }
        if pending == .insert || next == .insert { return .insert }
        return .append
    }

    /// Markdown, Obsidian and HTML links or embeds: `[[note]]`, `![[note]]`, `[text](target)`, `[ref]: target`,
    /// any `scheme://` or `scheme:` URL such as `mailto:`, and HTML tags that load or link something.
    static func addsLinkOrEmbed(_ text: String) -> Bool {
        let patterns = [
            #"\[\["#, #"\]\("#, #"(?m)^\s*\[[^\]]+\]:\s*\S"#, #"(?i)\b[a-z][a-z0-9+.-]*://"#,
            #"(?i)\b(mailto|data|javascript|file|obsidian|tel):"#,
            #"(?i)<\s*(a|img|iframe|script|object|embed|link|video|audio|source|svg|style|form|meta)\b"#,
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// Exact text equality, by UTF-8 bytes: Swift `==` treats canonically equivalent text (NFC and NFD) as equal,
    /// which would let a change overwrite a note whose bytes changed since it was read.
    static func sameBytes(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (let lhs?, let rhs?): return lhs.utf8.elementsEqual(rhs.utf8)
        default: return false
        }
    }
}
