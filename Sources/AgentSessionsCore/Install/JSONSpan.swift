import Foundation

/// A JSON value and where it sits in the file's bytes, so edits can splice text in place instead
/// of reformatting the file. Object members keep their keys and key offsets alongside their values.
struct JSONNode {
    enum Kind { case object, array, scalar }

    var kind: Kind
    var start: Int
    var end: Int
    var keys: [String] = []
    var keyStarts: [Int] = []
    var children: [JSONNode] = []

    /// The last member with this key, matching how JSON parsers resolve duplicates.
    func index(of key: String) -> Int? { keys.lastIndex(of: key) }

    /// Where each child begins: the key for an object member, the value for an array element.
    var childStarts: [Int] { kind == .object ? keyStarts : children.map(\.start) }
}

/// Byte-offset JSON structure parser. Structural characters are ASCII, so scanning UTF-8 bytes is
/// exact; values are validated separately by `JSONSerialization`.
struct JSONSpanParser {
    let bytes: [UInt8]
    private var index = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    private static let terminators: Set<UInt8> = Set(",}] \t\n\r".utf8)

    mutating func parse() throws -> JSONNode {
        skipSpace()
        let node = try value()
        skipSpace()
        guard index == bytes.count else { throw JSONHooksEditorError.invalidJSON }
        return node
    }

    private mutating func value() throws -> JSONNode {
        guard index < bytes.count else { throw JSONHooksEditorError.invalidJSON }
        let start = index
        switch bytes[index] {
        case UInt8(ascii: "{"): return try container(.object, start: start, close: "}")
        case UInt8(ascii: "["): return try container(.array, start: start, close: "]")
        case UInt8(ascii: "\""):
            try skipString()
        default:
            while index < bytes.count, !Self.terminators.contains(bytes[index]) { index += 1 }
            guard index > start else { throw JSONHooksEditorError.invalidJSON }
        }
        return JSONNode(kind: .scalar, start: start, end: index)
    }

    private mutating func container(_ kind: JSONNode.Kind, start: Int, close: Unicode.Scalar) throws -> JSONNode {
        var node = JSONNode(kind: kind, start: start, end: start)
        index += 1
        skipSpace()
        if take(close) {
            node.end = index
            return node
        }
        repeat {
            skipSpace()
            if kind == .object {
                let keyStart = index
                try skipString()
                node.keys.append(Self.decodeString(bytes[keyStart..<index]))
                node.keyStarts.append(keyStart)
                skipSpace()
                guard take(":") else { throw JSONHooksEditorError.invalidJSON }
                skipSpace()
            }
            node.children.append(try value())
            skipSpace()
        } while take(",")
        guard take(close) else { throw JSONHooksEditorError.invalidJSON }
        node.end = index
        return node
    }

    private static let whitespace: Set<UInt8> = Set(" \t\n\r".utf8)

    private mutating func skipSpace() {
        while index < bytes.count, Self.whitespace.contains(bytes[index]) { index += 1 }
    }

    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        guard index < bytes.count, bytes[index] == UInt8(ascii: character) else { return false }
        index += 1
        return true
    }

    private mutating func skipString() throws {
        guard take("\"") else { throw JSONHooksEditorError.invalidJSON }
        while index < bytes.count {
            let byte = bytes[index]
            index += byte == UInt8(ascii: "\\") ? 2 : 1
            if byte == UInt8(ascii: "\"") { return }
        }
        throw JSONHooksEditorError.invalidJSON
    }

    static func decodeString(_ literal: ArraySlice<UInt8>) -> String {
        (try? JSONSerialization.jsonObject(with: Data(literal), options: .fragmentsAllowed)) as? String ?? ""
    }
}

/// A JSON file edited by splicing: every byte outside an inserted or removed span is kept.
struct JSONDocument {
    private(set) var bytes: [UInt8]

    init(_ text: String) throws {
        bytes = Array(text.utf8)
        guard let root = try? JSONSerialization.jsonObject(with: Data(bytes)) else {
            throw JSONHooksEditorError.invalidJSON
        }
        guard root is [String: Any] else { throw JSONHooksEditorError.notAnObject }
    }

    /// The input was valid UTF-8 and every splice is whole UTF-8 strings at ASCII boundaries.
    var text: String { String(bytes: bytes, encoding: .utf8) ?? "" }

    func root() throws -> JSONNode {
        var parser = JSONSpanParser(bytes: bytes)
        return try parser.parse()
    }

    func value(of node: JSONNode) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(bytes[node.start..<node.end]), options: .fragmentsAllowed)
    }

    /// Adds an element after an array's last one, at that element's indentation.
    mutating func append(_ value: Any, to array: JSONNode) {
        if let last = array.children.last {
            let indent = indentation(at: last.start)
            splice(last.end..<last.end, ",\n" + indent + JSONWriter.render(value, indent: indent))
        } else {
            let base = indentation(at: array.start)
            let inner = base + "  "
            splice(array.start..<array.end, "[\n\(inner)\(JSONWriter.render(value, indent: inner))\n\(base)]")
        }
    }

    /// Adds a member after an object's last one, at that member's indentation.
    mutating func appendMember(_ key: String, _ value: Any, to object: JSONNode) {
        let member = { (indent: String) in "\(JSONWriter.scalar(key)): \(JSONWriter.render(value, indent: indent))" }
        if let last = object.children.last, let keyStart = object.keyStarts.last {
            let indent = indentation(at: keyStart)
            splice(last.end..<last.end, ",\n" + indent + member(indent))
        } else {
            let base = indentation(at: object.start)
            let inner = base + "  "
            splice(object.start..<object.end, "{\n\(inner)\(member(inner))\n\(base)}")
        }
    }

    /// Removes one member or element together with the comma and space that joined it.
    mutating func remove(child: Int, of container: JSONNode) {
        let starts = container.childStarts
        guard starts.count > 1 else {
            splice((container.start + 1)..<(container.end - 1), "")
            return
        }
        if child > 0 {
            splice(container.children[child - 1].end..<container.children[child].end, "")
        } else {
            splice(starts[0]..<starts[1], "")
        }
    }

    /// The leading whitespace of the line holding `offset`.
    func indentation(at offset: Int) -> String {
        var lineStart = offset
        while lineStart > 0, bytes[lineStart - 1] != UInt8(ascii: "\n") { lineStart -= 1 }
        var end = lineStart
        while end < bytes.count, bytes[end] == UInt8(ascii: " ") || bytes[end] == UInt8(ascii: "\t") { end += 1 }
        return String(bytes[lineStart..<end].map { Character(Unicode.Scalar($0)) })
    }

    private mutating func splice(_ range: Range<Int>, _ text: String) {
        bytes.replaceSubrange(range, with: Array(text.utf8))
    }
}

/// Deterministic pretty JSON for inserted values: two-space steps, `"key": value`, keys sorted, no
/// escaped slashes. The first line is left to the caller; later lines start from `indent`.
enum JSONWriter {
    static func render(_ value: Any, indent: String) -> String {
        let inner = indent + "  "
        switch value {
        case let object as [String: Any]:
            guard !object.isEmpty else { return "{}" }
            let members = object.keys.sorted().map { key in
                "\(inner)\(scalar(key)): \(render(object[key] ?? NSNull(), indent: inner))"
            }
            return "{\n" + members.joined(separator: ",\n") + "\n\(indent)}"
        case let array as [Any]:
            guard !array.isEmpty else { return "[]" }
            let items = array.map { "\(inner)\(render($0, indent: inner))" }
            return "[\n" + items.joined(separator: ",\n") + "\n\(indent)]"
        default:
            return scalar(value)
        }
    }

    static func scalar(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "true" : "false"
        }
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        else { return "null" }
        return String(bytes: data, encoding: .utf8) ?? "null"
    }
}
