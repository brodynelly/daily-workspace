import Foundation

/// The `/` menu's commands. Choosing one replaces the `/query` the user typed with its snippet.
enum QuickPanelNoteSlashCommand: String, CaseIterable, Identifiable {
    case heading1, heading2, heading3, bulletedList, numberedList, checklist, quote, codeBlock, divider, link
    case date, time, table

    var id: Self { self }

    var title: String {
        switch self {
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .bulletedList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .checklist: "Checklist"
        case .quote: "Quote"
        case .codeBlock: "Code Block"
        case .divider: "Divider"
        case .link: "Link"
        case .date: "Today's Date"
        case .time: "Time"
        case .table: "Table"
        }
    }

    var symbol: String {
        switch self {
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .bulletedList: "list.bullet"
        case .numberedList: "list.number"
        case .checklist: "checklist"
        case .quote: "text.quote"
        case .codeBlock: "chevron.left.forwardslash.chevron.right"
        case .divider: "minus"
        case .link: "link"
        case .date: "calendar"
        case .time: "clock"
        case .table: "tablecells"
        }
    }

    /// Extra words the filter matches, so `/h1`, `/todo` and `/hr` find their commands.
    private var keywords: String {
        switch self {
        case .heading1: "h1 title"
        case .heading2: "h2"
        case .heading3: "h3"
        case .bulletedList: "ul bullets unordered"
        case .numberedList: "ol numbers ordered"
        case .checklist: "todo task checkbox"
        case .quote: "blockquote"
        case .codeBlock: "fence pre"
        case .divider: "hr rule line separator"
        case .link: "url href"
        case .date: "date day yyyy-mm-dd"
        case .time: "now clock hh:mm"
        case .table: "grid columns"
        }
    }

    /// The snippet with `\n` for each line break and `‸` where the caret goes (the end when there is none). Date
    /// and time are filled in when chosen.
    var template: String {
        switch self {
        case .heading1: "# "
        case .heading2: "## "
        case .heading3: "### "
        case .bulletedList: "- "
        case .numberedList: "1. "
        case .checklist: "- [ ] "
        case .quote: "> "
        case .codeBlock: "```\n‸\n```"
        case .divider: "---\n"
        case .link: "[‸]()"
        case .date: "yyyy-MM-dd"
        case .time: "HH:mm"
        case .table: "| Column | Column |\n| --- | --- |\n| ‸ |  |"
        }
    }

    /// Snippets that start a block on a line of their own.
    var isBlock: Bool {
        switch self {
        case .link, .date, .time: false
        default: true
        }
    }

    /// Whether `query` (what follows the `/`) starts one of the command's words or its title without spaces.
    func matches(_ query: String) -> Bool {
        let query = query.lowercased()
        guard !query.isEmpty else { return true }
        let words = "\(title) \(keywords)".lowercased().split(separator: " ")
        return words.contains { $0.hasPrefix(query) }
            || title.lowercased().replacingOccurrences(of: " ", with: "").hasPrefix(query)
    }

    static func matching(_ query: String) -> [Self] { allCases.filter { $0.matches(query) } }
}

/// Slash-menu triggers and snippets as pure text edits.
enum QuickPanelNoteSlash {
    /// Whether a `/` typed at `location` opens the menu: at a line start or after a space or tab.
    static func opens(in text: String, at location: Int) -> Bool {
        let source = text as NSString
        guard location > 0, location <= source.length else { return location == 0 }
        let previous = source.character(at: location - 1)
        return previous == 0x20 || previous == 0x09 || previous == 0x0A || previous == 0x0D
    }

    /// Replaces `slash..<caret` (the `/` and its query) with `command`'s snippet and places the caret in it.
    static func apply(
        _ command: QuickPanelNoteSlashCommand, in text: String, slash: Int, caret: Int, now: Date,
        timeZone: TimeZone = .current
    ) -> QuickPanelNoteChange {
        let source = text as NSString
        let lineBreak = QuickPanelNoteLineBreak.of(text)
        let line = QuickPanelNoteLine.at(slash, in: source)
        let before = source.substring(with: NSRange(location: line.start, length: slash - line.start))
        let after = source.substring(with: NSRange(location: caret, length: max(0, line.contentsEnd - caret)))
        let atLineStart = before.allSatisfy { $0 == " " || $0 == "\t" }
        var lead = command.isBlock && !atLineStart ? "\n" : ""
        if command == .divider, !atLineStart || previousLineHasText(line, in: source) {
            // `---` under a line of text would make that line a heading, so keep a blank line above it.
            lead += "\n"
        }
        var body = command == .date || command == .time ? format(command.template, now, timeZone) : command.template
        if command == .codeBlock || command == .table, !after.isEmpty { body += "\n" }
        let snippet = (lead + body).replacingOccurrences(of: "\n", with: lineBreak, options: .literal) as NSString
        let marker = snippet.range(of: "‸", options: .literal)
        let caretInSnippet = marker.location == NSNotFound ? snippet.length : marker.location
        let replacement =
            marker.location == NSNotFound ? snippet as String : snippet.replacingCharacters(in: marker, with: "")
        return QuickPanelNoteChange(
            range: NSRange(location: slash, length: caret - slash), replacement: replacement,
            selection: NSRange(location: slash + caretInSnippet, length: 0))
    }

    private static func previousLineHasText(_ line: QuickPanelNoteLine, in source: NSString) -> Bool {
        guard line.start > 0 else { return false }
        let previous = QuickPanelNoteLine.at(line.start - 1, in: source)
        return !source.substring(with: previous.contents).allSatisfy(\.isWhitespace)
    }

    private static func format(_ pattern: String, _ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// Return in a list, and checkbox clicks, as pure text edits.
enum QuickPanelNoteList {
    /// Return at `selection` in a list item: a new item of the same kind (the next number, an unchecked box), or,
    /// on an empty item, the end of the list (its marker removed). Nil means an ordinary line break.
    static func continuation(in text: String, selection: NSRange) -> QuickPanelNoteChange? {
        guard selection.length == 0 else { return nil }
        let source = text as NSString
        let line = QuickPanelNoteLine.at(selection.location, in: source)
        let prefix = QuickPanelNoteBlockPrefix.parse(source.substring(with: line.contents))
        let contentStart = line.start + prefix.indent + prefix.length
        guard prefix.isList, selection.location >= contentStart else { return nil }
        let content = source.substring(with: NSRange(location: contentStart, length: line.contentsEnd - contentStart))
        if content.allSatisfy(\.isWhitespace) {
            return QuickPanelNoteChange(
                range: line.contents, replacement: "", selection: NSRange(location: line.start, length: 0))
        }
        let marker: String
        switch prefix.kind {
        case .bullet(let bullet): marker = bullet + " "
        case .numbered(let number, let delimiter): marker = "\(number + 1)\(delimiter) "
        case .checklist(let bullet, _): marker = bullet + " [ ] "
        case .none, .heading, .quote: return nil
        }
        let indent = source.substring(with: NSRange(location: line.start, length: prefix.indent))
        let insertion = QuickPanelNoteLineBreak.of(text) + indent + marker
        return QuickPanelNoteChange(
            range: selection, replacement: insertion,
            selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
    }

    /// The `[ ]` / `[x]` box at `index`, flipped. Nil when `index` is not on a box the styler draws, so a box in a
    /// quote toggles and one in fenced code or front matter is text.
    static func toggleCheckbox(in text: String, at index: Int, selection: NSRange) -> QuickPanelNoteChange? {
        for span in QuickPanelNoteMarkdown.spans(in: text) {
            guard case .checkbox(let checked) = span.kind, NSLocationInRange(index, span.range) else { continue }
            return QuickPanelNoteChange(
                range: NSRange(location: span.range.location + 1, length: 1), replacement: checked ? " " : "x",
                selection: selection)
        }
        return nil
    }
}
