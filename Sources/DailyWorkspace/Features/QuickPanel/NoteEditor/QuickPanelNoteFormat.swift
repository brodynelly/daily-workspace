import Foundation

/// The toolbar's and the shortcuts' format toggles as pure text edits: text and selection in, one
/// `QuickPanelNoteChange` out. Each toggles: applied twice, it gives back the original text.
enum QuickPanelNoteFormat {
    /// Inline marks that wrap the selection.
    enum Inline: CaseIterable {
        case bold, italic, strike, code

        var marker: String {
            switch self {
            case .bold: "**"
            case .italic: "*"
            case .strike: "~~"
            case .code: "`"
            }
        }

        /// Whether runs of the marker character on both sides (`before`, `after`) already hold this mark:
        /// `***x***` is bold and italic, `**x**` bold only.
        func wraps(before: Int, after: Int) -> Bool {
            let run = min(before, after)
            switch self {
            case .bold, .strike: return run >= 2
            case .italic: return run == 1 || run >= 3
            case .code: return run >= 1
            }
        }
    }

    /// Block marks set on every line the selection touches.
    enum Line: Equatable {
        case heading(Int)
        case bullet
        case numbered
        case checklist
        case quote

        func marker(index: Int) -> String {
            switch self {
            case .heading(let level): String(repeating: "#", count: min(max(level, 1), 6)) + " "
            case .bullet: "- "
            case .numbered: "\(index + 1). "
            case .checklist: "- [ ] "
            case .quote: "> "
            }
        }

        func matches(_ kind: QuickPanelNoteBlockPrefix.Kind) -> Bool {
            switch (self, kind) {
            case (.heading(let level), .heading(let other)): level == other
            case (.bullet, .bullet), (.numbered, .numbered), (.checklist, .checklist), (.quote, .quote): true
            default: false
            }
        }
    }

    // MARK: Inline

    /// Wraps the selection in `style`'s marks, or removes them when they are already there (just outside the
    /// selection or at its edges). An empty selection inserts an empty pair with the caret inside, or removes one.
    static func toggle(_ style: Inline, in text: String, selection: NSRange) -> QuickPanelNoteChange {
        let source = text as NSString
        let selection = trimmed(selection, in: source)
        let mark = style.marker
        let markLength = (mark as NSString).length
        let unit = (mark as NSString).character(at: 0)
        let start = selection.location
        let end = NSMaxRange(selection)

        let before = run(of: unit, in: source, from: start - 1, step: -1, limit: 0)
        let after = run(of: unit, in: source, from: end, step: 1, limit: source.length)
        if style.wraps(before: before, after: after) {
            let range = NSRange(location: start - markLength, length: selection.length + 2 * markLength)
            return QuickPanelNoteChange(
                range: range, replacement: source.substring(with: selection),
                selection: NSRange(location: start - markLength, length: selection.length))
        }
        if selection.length > 0 {
            let leading = run(of: unit, in: source, from: start, step: 1, limit: end)
            let trailing = run(of: unit, in: source, from: end - 1, step: -1, limit: start)
            if leading + trailing <= selection.length, style.wraps(before: leading, after: trailing) {
                let inner = NSRange(location: start + markLength, length: selection.length - 2 * markLength)
                return QuickPanelNoteChange(
                    range: selection, replacement: source.substring(with: inner),
                    selection: NSRange(location: start, length: inner.length))
            }
        }
        if style == .code, source.substring(with: selection).contains(where: \.isNewline) {
            return fence(selection, in: source, lineBreak: QuickPanelNoteLineBreak.of(text))
        }
        return QuickPanelNoteChange(
            range: selection, replacement: mark + source.substring(with: selection) + mark,
            selection: NSRange(location: start + markLength, length: selection.length))
    }

    /// `[label](url)` around the selection, or back to the label when the selection is a whole link. An empty
    /// selection inserts `[]()` with the caret in the label; a selected URL becomes the target.
    static func toggleLink(in text: String, selection: NSRange) -> QuickPanelNoteChange {
        let source = text as NSString
        let selection = trimmed(selection, in: source)
        let selected = source.substring(with: selection)
        let whole = NSRange(location: 0, length: (selected as NSString).length)
        if let link = linkPattern.firstMatch(in: selected, options: .anchored, range: whole), link.range == whole {
            let label = (selected as NSString).substring(with: link.range(at: 1))
            return QuickPanelNoteChange(
                range: selection, replacement: label,
                selection: NSRange(location: selection.location, length: (label as NSString).length))
        }
        let isURL = selected.hasPrefix("http://") || selected.hasPrefix("https://")
        if selected.isEmpty || isURL {
            return QuickPanelNoteChange(
                range: selection, replacement: "[](\(selected))",
                selection: NSRange(location: selection.location + 1, length: 0))
        }
        let replacement = "[\(selected)]()"
        let caret = selection.location + (replacement as NSString).length - 1
        return QuickPanelNoteChange(
            range: selection, replacement: replacement, selection: NSRange(location: caret, length: 0))
    }

    private static let linkPattern = QuickPanelNotePattern.make(#"\[([^\]\r\n]*)\]\(([^)\r\n]*)\)"#)

    /// Fences the lines a multi-line selection touches in a code block.
    private static func fence(_ selection: NSRange, in source: NSString, lineBreak: String) -> QuickPanelNoteChange {
        let lines = QuickPanelNoteLine.covering(selection, in: source)
        let first = lines[0]
        let last = lines[lines.count - 1]
        let body = source.substring(with: NSRange(location: first.start, length: last.contentsEnd - first.start))
        let opening = "```" + lineBreak
        let replacement = opening + body + lineBreak + "```"
        return QuickPanelNoteChange(
            range: NSRange(location: first.start, length: last.contentsEnd - first.start), replacement: replacement,
            selection: NSRange(location: first.start + (opening as NSString).length, length: (body as NSString).length))
    }

    /// The selection without leading or trailing spaces and line breaks (a double-clicked word's trailing space
    /// would make `**word **`, which is not bold). All-space selections stay as they are.
    private static func trimmed(_ selection: NSRange, in source: NSString) -> NSRange {
        var start = selection.location
        var end = NSMaxRange(selection)
        func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D }
        while start < end, isSpace(source.character(at: start)) { start += 1 }
        while end > start, isSpace(source.character(at: end - 1)) { end -= 1 }
        return start == end && selection.length > 0 ? selection : NSRange(location: start, length: end - start)
    }

    /// How many `unit`s run from `from` in direction `step`, stopping before `limit` (exclusive going forward,
    /// inclusive going back).
    private static func run(of unit: unichar, in source: NSString, from: Int, step: Int, limit: Int) -> Int {
        var count = 0
        var index = from
        while step > 0 ? index < limit : index >= limit, index >= 0, index < source.length,
            source.character(at: index) == unit
        {
            count += 1
            index += step
        }
        return count
    }

    // MARK: Lines

    /// Sets `style` on every line the selection touches, or removes it when every non-blank line already has it.
    /// Another block marker on a line is replaced; indentation is kept.
    static func toggle(_ style: Line, in text: String, selection: NSRange) -> QuickPanelNoteChange {
        let source = text as NSString
        let lines = QuickPanelNoteLine.covering(selection, in: source)
        let prefixes = lines.map { QuickPanelNoteBlockPrefix.parse(source.substring(with: $0.contents)) }
        let filled = lines.indices.filter { lines.count == 1 || !isBlank(lines[$0], prefixes[$0], in: source) }
        let removing = !filled.isEmpty && filled.allSatisfy { style.matches(prefixes[$0].kind) }
        var markers: [String?] = Array(repeating: nil, count: lines.count)
        for (order, index) in filled.enumerated() {
            markers[index] = removing ? "" : style.marker(index: order)
        }
        return rewrite(lines, prefixes: prefixes, markers: markers, in: source, selection: selection)
    }

    /// The toolbar's heading button: no heading → `#` → `##` → `###` → no heading, from the first line's level.
    static func cycleHeading(in text: String, selection: NSRange) -> QuickPanelNoteChange {
        let source = text as NSString
        let first = QuickPanelNoteLine.at(selection.location, in: source)
        let level: Int
        if case .heading(let current) = QuickPanelNoteBlockPrefix.parse(source.substring(with: first.contents)).kind {
            level = current >= 3 ? 0 : current + 1
        } else {
            level = 1
        }
        let lines = QuickPanelNoteLine.covering(selection, in: source)
        let prefixes = lines.map { QuickPanelNoteBlockPrefix.parse(source.substring(with: $0.contents)) }
        let markers: [String?] = lines.indices.map { index in
            lines.count > 1 && isBlank(lines[index], prefixes[index], in: source)
                ? nil : (level == 0 ? "" : Line.heading(level).marker(index: 0))
        }
        return rewrite(lines, prefixes: prefixes, markers: markers, in: source, selection: selection)
    }

    private static func isBlank(_ line: QuickPanelNoteLine, _ prefix: QuickPanelNoteBlockPrefix, in source: NSString)
        -> Bool
    {
        prefix.kind == .none && source.substring(with: line.contents).allSatisfy(\.isWhitespace)
    }

    /// Replaces each line's marker with `markers[i]` (nil keeps the line as it is) and maps the selection so the
    /// caret keeps its place in the line's text.
    private static func rewrite(
        _ lines: [QuickPanelNoteLine], prefixes: [QuickPanelNoteBlockPrefix], markers: [String?], in source: NSString,
        selection: NSRange
    ) -> QuickPanelNoteChange {
        let blockStart = lines[0].start
        let blockEnd = lines[lines.count - 1].end
        var replacement = ""
        var deltas: [Int] = []
        var total = 0
        for (index, line) in lines.enumerated() {
            let prefix = prefixes[index]
            let text = source.substring(with: NSRange(location: line.start, length: line.end - line.start)) as NSString
            deltas.append(total)
            guard let marker = markers[index] else {
                replacement += text as String
                continue
            }
            replacement +=
                text.substring(to: prefix.indent) + marker + text.substring(from: prefix.indent + prefix.length)
            total += (marker as NSString).length - prefix.length
        }
        func map(_ offset: Int) -> Int {
            if offset < blockStart { return offset }
            if offset >= blockEnd && offset > lines[lines.count - 1].contentsEnd { return offset + total }
            guard let index = lines.lastIndex(where: { $0.start <= offset }) else { return offset }
            let line = lines[index]
            let prefix = prefixes[index]
            let column = offset - line.start
            let newStart = line.start + deltas[index]
            guard let marker = markers[index], column >= prefix.indent else { return newStart + column }
            return newStart + prefix.indent + (marker as NSString).length
                + max(0, column - prefix.indent - prefix.length)
        }
        let start = map(selection.location)
        let end = map(NSMaxRange(selection))
        return QuickPanelNoteChange(
            range: NSRange(location: blockStart, length: blockEnd - blockStart), replacement: replacement,
            selection: NSRange(location: start, length: max(0, end - start)))
    }
}
