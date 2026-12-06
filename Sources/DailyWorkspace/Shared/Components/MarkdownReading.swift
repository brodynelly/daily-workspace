import Foundation

/// Obsidian note text turned into plain Markdown for a reading view (Today's note), so the page reads as
/// published rather than as source. Display only: the note on disk is never touched, nothing is loaded, and no
/// link opens a vault location.
///
/// - `%%comments%%` (inline, or a block between lines of `%%`) are dropped.
/// - `![[embed]]` becomes "↳ embed" (the file is never loaded).
/// - `[[target|alias]]` becomes *alias*, `[[folder/Note#Heading]]` becomes *Note › Heading*.
/// - A callout opener `> [!note] Title` becomes `> **Title**` (or the callout's kind when it has no title).
/// - A block id (`^abc123`) at a line's end is dropped.
/// - Text inside fenced code and inline code spans stays exactly as written.
enum MarkdownReading {
    static func readable(_ text: String) -> String {
        var inFence = false
        var inComment = false
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inComment, trimmed.hasPrefix("```") {
                inFence.toggle()
                lines.append(line)
                continue
            }
            if inFence {
                lines.append(line)
                continue
            }
            // Comments may span lines and open or close beside text: drop what lies between `%%` pairs, and drop
            // a line that held nothing else.
            guard let visible = withoutComments(line, inComment: &inComment) else { continue }
            lines.append(readableLine(visible))
        }
        return lines.joined(separator: "\n")
    }

    /// The line without the parts inside `%%` comments, carrying whether a comment is still open into the next
    /// line. Backtick code spans are left alone. Nil when the line was only comment.
    static func withoutComments(_ line: String, inComment: inout Bool) -> String? {
        var kept = ""
        var inCode = false
        var touched = inComment
        var index = line.startIndex
        while index < line.endIndex {
            let next = line.index(after: index)
            if !inComment, line[index] == "`" { inCode.toggle() }
            if !inCode, line[index] == "%", next < line.endIndex, line[next] == "%" {
                inComment.toggle()
                touched = true
                index = line.index(after: next)
                continue
            }
            if !inComment { kept.append(line[index]) }
            index = next
        }
        if touched, kept.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        return kept
    }

    static func readableLine(_ line: String) -> String {
        // Inline code spans (between backticks) stay exactly as written; only the prose around them is converted.
        // An unmatched trailing backtick opens no span, so the text after it is prose.
        let parts = callout(line).components(separatedBy: "`")
        let closed = parts.count % 2 == 1
        let converted = parts.enumerated().map { index, part in
            index % 2 == 1 && (closed || index < parts.count - 1) ? part : prose(part)
        }
        return replacing(converted.joined(separator: "`"), pattern: #"\s\^[A-Za-z0-9-]+$"#) { _ in "" }
    }

    private static func prose(_ text: String) -> String {
        var text = replacing(text, pattern: #"%%.*?%%"#) { _ in "" }
        text = replacing(text, pattern: #"!\[\[([^\]\n]+)\]\]"#) { "↳ " + display($0) }
        return replacing(text, pattern: #"\[\[([^\]\n]+)\]\]"#) { "*" + display($0) + "*" }
    }

    /// `folder/Note#Heading|Alias` → "Alias"; without an alias, "Note › Heading".
    static func display(_ inner: String) -> String {
        let parts = inner.split(separator: "|", maxSplits: 1).map(String.init)
        if parts.count == 2, !parts[1].trimmingCharacters(in: .whitespaces).isEmpty {
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
        let target = parts.first ?? inner
        let pieces = target.split(separator: "#", maxSplits: 1).map(String.init)
        var name = (pieces.first ?? target).components(separatedBy: "/").last ?? target
        if name.lowercased().hasSuffix(".md") { name = String(name.dropLast(3)) }
        if pieces.count == 2 {
            let heading = pieces[1].hasPrefix("^") ? "" : " › " + pieces[1]
            return name.isEmpty ? pieces[1] : name + heading
        }
        return name
    }

    /// `> [!warning]- Title` → `> **Title**`; `> [!tip]` → `> **Tip**`.
    static func callout(_ line: String) -> String {
        guard let match = line.range(of: #"^(\s*>\s*)\[!([A-Za-z-]+)\][+-]?\s*(.*)$"#, options: .regularExpression)
        else { return line }
        let text = String(line[match])
        let regex = try? NSRegularExpression(pattern: #"^(\s*>\s*)\[!([A-Za-z-]+)\][+-]?\s*(.*)$"#)
        guard let regex,
            let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let prefix = Range(result.range(at: 1), in: text), let kind = Range(result.range(at: 2), in: text),
            let title = Range(result.range(at: 3), in: text)
        else { return line }
        let heading = text[title].isEmpty ? text[kind].capitalized : String(text[title])
        return "\(text[prefix])**\(heading)**"
    }

    /// Replaces each match of `pattern`, giving `transform` the first capture group (or the whole match).
    private static func replacing(_ text: String, pattern: String, _ transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: range) {
            guard let whole = Range(match.range, in: text) else { continue }
            let captured =
                match.numberOfRanges > 1 ? Range(match.range(at: 1), in: text).map { String(text[$0]) } : nil
            result += text[cursor..<whole.lowerBound]
            result += transform(captured ?? String(text[whole]))
            cursor = whole.upperBound
        }
        result += text[cursor...]
        return result
    }
}
