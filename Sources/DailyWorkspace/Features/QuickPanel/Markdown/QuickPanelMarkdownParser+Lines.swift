import Foundation

/// How the parser reads one line: each returns nil (or false) when the line is not that construct, so it falls
/// through to plain text.
extension QuickPanelMarkdownParser {
    /// Leading spaces and tabs as columns (a tab reaches the next multiple of 4), and the rest of the line.
    static func indentation(_ line: String) -> (columns: Int, rest: String) {
        var columns = 0
        var start = line.startIndex
        while start < line.endIndex, line[start] == " " || line[start] == "\t" {
            columns += line[start] == "\t" ? 4 - columns % 4 : 1
            start = line.index(after: start)
        }
        return (columns, String(line[start...]))
    }

    static func trimmingTrailing(_ text: String) -> String {
        guard let last = text.lastIndex(where: { $0 != " " && $0 != "\t" }) else { return "" }
        return String(text[...last])
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// `line` without up to `columns` leading spaces: a fence's own indent, taken off each of its lines.
    static func dropIndent(_ line: String, columns: Int) -> String {
        var start = line.startIndex
        var dropped = 0
        while dropped < columns, start < line.endIndex, line[start] == " " {
            dropped += 1
            start = line.index(after: start)
        }
        return String(line[start...])
    }

    /// An opening fence: three or more backticks or tildes, then an optional language.
    static func fence(_ line: String) -> Fence? {
        guard let mark = line.first, mark == "`" || mark == "~" else { return nil }
        let count = line.prefix { $0 == mark }.count
        guard count >= 3 else { return nil }
        let info = line.dropFirst(count).trimmingCharacters(in: .whitespaces)
        if mark == "`", info.contains("`") { return nil }
        return Fence(mark: mark, count: count, language: info.split(separator: " ").first.map(String.init) ?? "")
    }

    static func closes(_ line: String, _ fence: Fence) -> Bool {
        line.count >= fence.count && line.allSatisfy { $0 == fence.mark }
    }

    /// `# Title` to `###### Title`, with any closing `#` run taken off.
    static func heading(_ line: String) -> Kind? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        if let last = text.lastIndex(where: { $0 != "#" }) {
            if text[last] == " " || text[last] == "\t", text.index(after: last) < text.endIndex {
                text = String(text[..<last]).trimmingCharacters(in: .whitespaces)
            }
        } else {
            text = ""
        }
        return .heading(level: level, text: .init(text))
    }

    /// `===` under a paragraph makes it a level-1 heading, `---` a level-2 one (Obsidian, CommonMark).
    static func setextLevel(_ line: String) -> Int? {
        if line.allSatisfy({ $0 == "=" }) { return 1 }
        if line.count >= 2, line.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " && $0 != "\t" }
        guard let mark = marks.first, mark == "-" || mark == "*" || mark == "_", marks.count >= 3 else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    /// `- `, `* `, `+ `, `1. ` or `1) `, and a `[ ]` or `[x]` box after the marker.
    static func listItem(_ line: String) -> (marker: Document.ListMarker, text: String)? {
        guard let first = line.first else { return nil }
        var marker: Document.ListMarker
        let rest: Substring
        if first == "-" || first == "*" || first == "+" {
            marker = .bullet
            rest = line.dropFirst()
        } else {
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count), let delimiter = line.dropFirst(digits.count).first,
                delimiter == "." || delimiter == ")"
            else { return nil }
            marker = .number(String(digits) + String(delimiter))
            rest = line.dropFirst(digits.count + 1)
        }
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = String(rest.drop { $0 == " " || $0 == "\t" })
        if let box = taskBox(text) {
            marker = .task(done: box.done)
            text = box.text
        }
        return (marker, text)
    }

    static func taskBox(_ text: String) -> (done: Bool, text: String)? {
        let box = text.prefix(3)
        guard box == "[ ]" || box == "[x]" || box == "[X]" else { return nil }
        let after = text.dropFirst(3)
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        return (box != "[ ]", String(after.drop { $0 == " " || $0 == "\t" }))
    }

    /// The name of the one image or embed that fills `line`, or nil when the line holds anything else.
    static func embed(_ line: String) -> String? {
        guard line.hasPrefix("!") else { return nil }
        let runs = QuickPanelMarkdownInline.parse(line)
        guard runs.count == 1, runs[0].kind == .embed else { return nil }
        return runs[0].text
    }

    /// `[!type]` with an optional fold mark and title. Without a title, the type names it (`[!tip]` reads "Tip").
    static func calloutHeader(_ line: String) -> (type: String, title: String)? {
        guard line.hasPrefix("[!"), let close = line.firstIndex(of: "]") else { return nil }
        let type = line[line.index(line.startIndex, offsetBy: 2)..<close]
        guard !type.isEmpty, type.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        var rest = line[line.index(after: close)...]
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return (String(type), title.isEmpty ? type.prefix(1).uppercased() + type.dropFirst().lowercased() : title)
    }

    /// A table row's cells, trimmed. A pipe inside a code span or after a backslash stays in its cell.
    static func cells(_ line: String) -> [String] {
        var body = Substring(line)
        if body.hasPrefix("|") { body = body.dropFirst() }
        if body.hasSuffix("|"), !body.hasSuffix("\\|") { body = body.dropLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        var inCode = false
        for character in body {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "`" {
                inCode.toggle()
            } else if character == "|", !inCode {
                cells.append(trimmed(current))
                current = ""
                continue
            }
            current.append(character)
        }
        cells.append(trimmed(current))
        return cells
    }

    /// A delimiter row (`| --- | :-: | --: |`), as one alignment per column.
    static func alignments(_ line: String) -> [Document.Alignment]? {
        guard line.contains("|"), line.contains("-") else { return nil }
        var result: [Document.Alignment] = []
        for cell in cells(line) {
            let leading = cell.hasPrefix(":")
            let trailing = cell.count > 1 && cell.hasSuffix(":")
            let dashes = cell.dropFirst(leading ? 1 : 0).dropLast(trailing ? 1 : 0)
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            result.append(leading && trailing ? .center : trailing ? .trailing : .leading)
        }
        return result
    }

    static func fit(_ cells: [String], to count: Int) -> [String] {
        cells.count >= count ? Array(cells.prefix(count)) : cells + Array(repeating: "", count: count - cells.count)
    }

    /// Front matter as `key: value` lines. List items join their key's value with commas; matching quotes around
    /// a value and block-scalar marks (`|`, `>`) are YAML syntax and are not shown.
    static func properties(_ lines: ArraySlice<String>) -> [Document.Property] {
        var keys: [String] = []
        var values: [String] = []
        for line in lines {
            let text = trimmed(line)
            guard !text.isEmpty, !text.hasPrefix("#") else { continue }
            let indented = line.first == " " || line.first == "\t"
            if let last = values.indices.last, text == "-" || text.hasPrefix("- ") {
                let item = unquote(trimmed(String(text.dropFirst())))
                values[last] = values[last].isEmpty ? item : values[last] + ", " + item
            } else if !indented, let colon = text.firstIndex(of: ":"), colon != text.startIndex {
                keys.append(trimmed(String(text[..<colon])))
                let value = unquote(trimmed(String(text[text.index(after: colon)...])))
                values.append(["|", "|-", "|+", ">", ">-", ">+"].contains(value) ? "" : value)
            } else if let last = values.indices.last {
                values[last] = values[last].isEmpty ? text : values[last] + " " + text
            } else {
                keys.append("")
                values.append(text)
            }
        }
        return zip(keys, values).map { Document.Property(key: $0, value: $1) }
    }

    static func unquote(_ value: String) -> String {
        guard value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first else {
            return value
        }
        return String(value.dropFirst().dropLast())
    }
}
