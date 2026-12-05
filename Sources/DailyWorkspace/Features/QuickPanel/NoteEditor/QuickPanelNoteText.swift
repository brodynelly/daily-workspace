import Foundation

/// One edit the note editor makes for the user (a format toggle, a slash snippet, a list continuation, a checkbox
/// click): replace `range` with `replacement`, then select `selection` in the edited text. The text view applies it
/// as one ordinary undoable change. Offsets are UTF-16, like `NSRange` in AppKit.
struct QuickPanelNoteChange: Equatable {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    /// The text and selection after the change. Everything outside `range` keeps its exact UTF-16 code units.
    func applied(to text: String) -> (text: String, selection: NSRange) {
        ((text as NSString).replacingCharacters(in: range, with: replacement), selection)
    }
}

/// The smallest edit from one text to another: the common UTF-16 prefix and suffix are kept and only the span
/// between them is replaced. Used when the document's owner changes the text under the editor.
enum QuickPanelNoteDiff {
    /// The edit, with `selection` (in `old`) mapped into the new text: kept before the span, shifted by the length
    /// change after it, and held inside the replacement when it was inside the replaced span.
    static func change(from old: String, to new: String, selection: NSRange) -> QuickPanelNoteChange {
        let before = old as NSString
        let after = new as NSString
        var prefix = 0
        let shortest = min(before.length, after.length)
        while prefix < shortest, before.character(at: prefix) == after.character(at: prefix) { prefix += 1 }
        // Never split a surrogate pair: the replacement must be whole characters.
        if prefix > 0, prefix < shortest, isHighSurrogate(before.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = 0
        while suffix < shortest - prefix,
            before.character(at: before.length - 1 - suffix) == after.character(at: after.length - 1 - suffix)
        {
            suffix += 1
        }
        if suffix > 0, suffix < before.length - prefix, isLowSurrogate(before.character(at: before.length - suffix)) {
            suffix -= 1
        }
        let range = NSRange(location: prefix, length: before.length - prefix - suffix)
        let replacement = after.substring(with: NSRange(location: prefix, length: after.length - prefix - suffix))
        let delta = after.length - before.length
        func map(_ offset: Int) -> Int {
            if offset <= range.location { return offset }
            if offset >= NSMaxRange(range) { return offset + delta }
            return range.location + min(offset - range.location, (replacement as NSString).length)
        }
        let start = map(selection.location)
        let end = map(NSMaxRange(selection))
        return QuickPanelNoteChange(
            range: range, replacement: replacement, selection: NSRange(location: start, length: max(0, end - start)))
    }

    private static func isHighSurrogate(_ unit: unichar) -> Bool { (0xD800...0xDBFF).contains(unit) }
    private static func isLowSurrogate(_ unit: unichar) -> Bool { (0xDC00...0xDFFF).contains(unit) }
}

/// One line of a note in UTF-16 offsets: `start..<contentsEnd` is its text, `contentsEnd..<end` its terminator
/// (`\n`, `\r\n`, `\r` or none on the last line).
struct QuickPanelNoteLine: Equatable {
    let start: Int
    let end: Int
    let contentsEnd: Int

    var contents: NSRange { NSRange(location: start, length: contentsEnd - start) }

    /// The line containing `location` (a caret at the very end belongs to the last line).
    static func at(_ location: Int, in text: NSString) -> Self {
        var start = 0
        var end = 0
        var contentsEnd = 0
        let clamped = min(max(location, 0), text.length)
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: clamped, length: 0))
        return Self(start: start, end: end, contentsEnd: contentsEnd)
    }

    /// Every line a selection touches. A selection that ends just after a line break leaves the next line alone.
    static func covering(_ selection: NSRange, in text: NSString) -> [Self] {
        var length = selection.length
        if length > 0 {
            let last = text.character(at: NSMaxRange(selection) - 1)
            if last == 0x0A || last == 0x0D { length -= 1 }
        }
        let stop = selection.location + length
        var lines: [Self] = []
        var location = selection.location
        repeat {
            let line = at(location, in: text)
            lines.append(line)
            guard line.end > location else { break }
            location = line.end
        } while location < stop
        return lines
    }
}

/// The block marker at the start of a line: a heading's `#`s, a list bullet or number, a checkbox or a quote's `>`.
struct QuickPanelNoteBlockPrefix: Equatable {
    enum Kind: Equatable {
        case none
        case heading(Int)
        case bullet(String)
        case numbered(Int, String)
        case checklist(String, checked: Bool)
        case quote
    }

    /// UTF-16 length of the spaces and tabs before the marker.
    var indent = 0
    var kind = Kind.none
    /// UTF-16 length of the marker after the indent, its following spaces included.
    var length = 0

    var isList: Bool {
        switch kind {
        case .bullet, .numbered, .checklist: true
        case .none, .heading, .quote: false
        }
    }

    private static let heading = QuickPanelNotePattern.make(#"(#{1,6})(?:[ \t]+|$)"#)
    private static let checklist = QuickPanelNotePattern.make(#"([-*+])[ \t]+\[([ xX])\](?:[ \t]+|$)"#)
    private static let bullet = QuickPanelNotePattern.make(#"([-*+])[ \t]+"#)
    private static let numbered = QuickPanelNotePattern.make(#"([0-9]{1,9})([.)])[ \t]+"#)
    private static let quote = QuickPanelNotePattern.make(#">[ \t]?"#)

    /// Reads the marker of `line` (its text without the terminator).
    static func parse(_ line: String) -> Self {
        let text = line as NSString
        var indent = 0
        while indent < text.length, text.character(at: indent) == 0x20 || text.character(at: indent) == 0x09 {
            indent += 1
        }
        let rest = NSRange(location: indent, length: text.length - indent)
        func match(_ pattern: NSRegularExpression) -> NSTextCheckingResult? {
            pattern.firstMatch(in: line, options: .anchored, range: rest)
        }
        if let found = match(heading) {
            return Self(indent: indent, kind: .heading(found.range(at: 1).length), length: found.range.length)
        }
        if let found = match(checklist) {
            let checked = text.substring(with: found.range(at: 2)) != " "
            return Self(
                indent: indent, kind: .checklist(text.substring(with: found.range(at: 1)), checked: checked),
                length: found.range.length)
        }
        if let found = match(bullet) {
            return Self(
                indent: indent, kind: .bullet(text.substring(with: found.range(at: 1))), length: found.range.length)
        }
        if let found = match(numbered) {
            let number = Int(text.substring(with: found.range(at: 1))) ?? 1
            let kind = Kind.numbered(number, text.substring(with: found.range(at: 2)))
            return Self(indent: indent, kind: kind, length: found.range.length)
        }
        if let found = match(quote) {
            return Self(indent: indent, kind: .quote, length: found.range.length)
        }
        return Self(indent: indent)
    }
}

/// The editor's regular expressions: compile-time literals that `QuickPanelNoteEditorTests` exercise.
enum QuickPanelNotePattern {
    static func make(_ pattern: String) -> NSRegularExpression {
        // A typo in a literal pattern should fail the tests, not ship.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }
}

/// The line break new lines use: the note's own (`\r\n` when its first line break is one), so the editor never
/// mixes line endings into a note.
enum QuickPanelNoteLineBreak {
    static func of(_ text: String) -> String {
        let units = text.utf16
        guard let index = units.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) else { return "\n" }
        if units[index] == 0x0D {
            let next = units.index(after: index)
            return next < units.endIndex && units[next] == 0x0A ? "\r\n" : "\r"
        }
        return "\n"
    }
}

/// Word and character counts for the toolbar. Words are runs of non-space text holding a letter or digit, so
/// Markdown marks (`-`, `#`, `[ ]`) do not count.
struct QuickPanelNoteCounts: Equatable {
    let words: Int
    let characters: Int

    init(_ text: String) {
        characters = text.count
        words =
            text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
            .count
    }

    var label: String {
        "\(words) \(words == 1 ? "word" : "words") · \(characters) \(characters == 1 ? "character" : "characters")"
    }
}

/// The save phase shown at the right of the toolbar. "Saved" appears only in `.saved`, and only while nothing was
/// typed since; failure and conflict reasons are errors.
enum QuickPanelNotePhaseLabel {
    static func label(
        phase: QuickPanelNoteDocument.Phase, isDirty: Bool, isNew: Bool
    ) -> (text: String, isError: Bool) {
        switch phase {
        case .saving: ("Saving…", false)
        case .saved: (isDirty ? "Edited" : "Saved", false)
        case .failed(let reason), .conflict(let reason): (reason, true)
        case .idle: (isDirty ? "Edited" : (isNew ? "New" : ""), false)
        }
    }
}
