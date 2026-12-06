import Foundation

/// Newline-delimited JSON framing for Luuna's agent socket (protocol v1): one UTF-8 JSON object per `\n`-terminated
/// line. Bytes arrive in arbitrary chunks; `push` returns every line they complete. The caps differ by direction
/// (amendment A10): the host accepts client lines up to 4 MiB, and the client reads host lines up to 64 MiB, since a
/// `history` reply can be large.
public struct JSONLFramer: Sendable {
    /// The cap on a line the client sends, 4 MiB, without the newline.
    public static let maxLineBytes = 4 * 1024 * 1024
    /// The cap on a line the client reads, 64 MiB, without the newline.
    public static let maxInboundLineBytes = 64 * 1024 * 1024

    public enum Failure: Error, Equatable, Sendable {
        /// A line (complete or still arriving) passed the cap. The stream cannot be resynchronized.
        case lineTooLong
        /// An outgoing message contains a raw newline, which would split it into two lines.
        case embeddedNewline
    }

    public let maxLineBytes: Int
    /// Bytes of the line that has not ended yet. Only new bytes are searched for a newline, so a long line arriving in
    /// many chunks costs linear time.
    private var buffer = Data()

    public init(maxLineBytes: Int = JSONLFramer.maxLineBytes) {
        self.maxLineBytes = maxLineBytes
    }

    /// Bytes buffered toward a line that has not ended yet.
    public var pendingBytes: Int { buffer.count }

    /// Append `bytes` and return the lines they complete, without their newlines. Blank lines are skipped and a
    /// trailing `\r` is dropped. Throws once a line passes the cap, even before it ends.
    public mutating func push(_ bytes: Data) throws -> [Data] {
        var lines: [Data] = []
        var rest = bytes[...]
        while let newline = rest.firstIndex(of: 0x0A) {
            buffer.append(contentsOf: rest[rest.startIndex..<newline])
            rest = rest[rest.index(after: newline)...]
            var line = buffer
            buffer = Data()
            if line.last == 0x0D { line.removeLast() }
            guard line.count <= maxLineBytes else { throw Failure.lineTooLong }
            if !line.isEmpty { lines.append(line) }
        }
        buffer.append(contentsOf: rest)
        guard buffer.count <= maxLineBytes else { throw Failure.lineTooLong }
        return lines
    }

    /// One outgoing line: `message` plus `\n`. Refuses a message over the cap or with a raw newline in it (valid
    /// compact JSON never has one: newlines inside strings are escaped).
    public static func frame(_ message: Data, maxLineBytes: Int = JSONLFramer.maxLineBytes) throws -> Data {
        guard message.count <= maxLineBytes else { throw Failure.lineTooLong }
        guard !message.contains(0x0A) else { throw Failure.embeddedNewline }
        var framed = message
        framed.append(0x0A)
        return framed
    }
}

/// Byte spans of JSON values, cut from the original bytes without parsing and re-encoding them. Luuna sends the
/// provider's assistant message byte-for-byte (thinking signatures included); the Assistant's transcript keeps
/// exactly those bytes, so they are sliced out here rather than decoded.
public enum RawJSON {
    /// Each member of a JSON object as the exact bytes of its value, keyed by member name (a repeated name keeps
    /// its last value). Nil when `data` is not a well-formed object.
    public static func members(of data: Data) -> [String: Data]? {
        var scanner = Scanner(Array(data))
        guard scanner.consume(UInt8(ascii: "{")) else { return nil }
        var result: [String: Data] = [:]
        if scanner.consume(UInt8(ascii: "}")) { return scanner.atEnd ? result : nil }
        while true {
            guard let keyRange = scanner.string(), let key = scanner.decodeString(keyRange),
                scanner.consume(UInt8(ascii: ":")), let valueRange = scanner.value()
            else { return nil }
            result[key] = scanner.slice(valueRange)
            if scanner.consume(UInt8(ascii: ",")) { continue }
            guard scanner.consume(UInt8(ascii: "}")), scanner.atEnd else { return nil }
            return result
        }
    }

    /// Each element of a JSON array as its exact bytes, in order. Nil when `data` is not a well-formed array.
    public static func elements(of data: Data) -> [Data]? {
        var scanner = Scanner(Array(data))
        guard scanner.consume(UInt8(ascii: "[")) else { return nil }
        var result: [Data] = []
        if scanner.consume(UInt8(ascii: "]")) { return scanner.atEnd ? result : nil }
        while true {
            guard let range = scanner.value() else { return nil }
            result.append(scanner.slice(range))
            if scanner.consume(UInt8(ascii: ",")) { continue }
            guard scanner.consume(UInt8(ascii: "]")), scanner.atEnd else { return nil }
            return result
        }
    }

    /// Finds value boundaries. It trusts the bytes to be JSON that a parser accepted; it only has to find where
    /// each value starts and ends, honoring strings and escapes.
    private struct Scanner {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var atEnd: Bool {
            var probe = self
            probe.skipSpace()
            return probe.index == bytes.count
        }

        func slice(_ range: Range<Int>) -> Data { Data(bytes[range]) }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }

        /// Skips whitespace, then `byte` if it is next.
        mutating func consume(_ byte: UInt8) -> Bool {
            skipSpace()
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }

        /// The range of the string starting at the next non-space byte, quotes included.
        mutating func string() -> Range<Int>? {
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return nil }
            let start = index
            return skipString() ? start..<index : nil
        }

        func decodeString(_ range: Range<Int>) -> String? {
            (try? JSONSerialization.jsonObject(with: slice(range), options: .fragmentsAllowed)) as? String
        }

        /// The range of the value starting at the next non-space byte.
        mutating func value() -> Range<Int>? {
            skipSpace()
            guard index < bytes.count else { return nil }
            let start = index
            switch bytes[index] {
            case UInt8(ascii: "\""):
                guard skipString() else { return nil }
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                guard skipContainer() else { return nil }
            default:
                while index < bytes.count, !Self.endsScalar(bytes[index]) { index += 1 }
                guard index > start else { return nil }
            }
            return start..<index
        }

        /// At an opening quote: moves past the closing quote.
        private mutating func skipString() -> Bool {
            index += 1
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\\"): index += 2
                case UInt8(ascii: "\""):
                    index += 1
                    return true
                default: index += 1
                }
            }
            return false
        }

        /// At `{` or `[`: moves past the matching close, skipping strings so brackets inside them don't count.
        private mutating func skipContainer() -> Bool {
            var depth = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "\"") {
                    guard skipString() else { return false }
                    continue
                }
                if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") { depth += 1 }
                if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") { depth -= 1 }
                index += 1
                if depth == 0 { return true }
            }
            return false
        }

        private static func endsScalar(_ byte: UInt8) -> Bool {
            [UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"), 0x20, 0x09, 0x0A, 0x0D].contains(byte)
        }
    }
}
