import Foundation

/// Why a document could not be read as a feed.
public enum FeedParseError: Error, Equatable, Sendable {
    /// Not XML, or XML whose root is not `rss`, `feed` or `rdf:RDF`.
    case notAFeed
    case malformed(line: Int)
}

/// A parsed feed: its entries, and how many items were skipped (no title, or no usable identity).
public struct ParsedFeed: Equatable, Sendable {
    public var entries: [FeedEntry]
    public var skipped: Int
}

/// Reads RSS 2.0, RSS 1.0 (RDF) and Atom into `FeedEntry` values. External entities are never resolved, text is
/// stripped of markup and bounded, and only `http`/`https` links survive. At most `limit` entries are kept.
public enum FeedParser {
    public static let summaryLimit = 320
    public static let titleLimit = 200

    public static func parse(_ data: Data, sourceID: String, limit: Int = 50) throws -> ParsedFeed {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        guard delegate.sawFeedRoot else { throw FeedParseError.notAFeed }
        if !ok && delegate.items.isEmpty { throw FeedParseError.malformed(line: parser.lineNumber) }

        var entries: [FeedEntry] = []
        var seen = Set<String>()
        var skipped = 0
        for item in delegate.items {
            guard entries.count < limit else { break }
            guard let entry = entry(from: item, sourceID: sourceID), seen.insert(entry.id).inserted else {
                skipped += 1
                continue
            }
            entries.append(entry)
        }
        return ParsedFeed(entries: entries, skipped: skipped)
    }

    private static func entry(from item: RawItem, sourceID: String) -> FeedEntry? {
        let title = FeedText.plain(item.title, limit: titleLimit)
        guard !title.isEmpty else { return nil }
        let link = webURL(item.link)
        let candidates = [item.guid, item.link, title].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let identity = candidates.first(where: { !$0.isEmpty }) ?? title
        return FeedEntry(
            id: "\(sourceID)|\(identity)", sourceID: sourceID, title: title, link: link,
            summary: FeedText.plain(item.summary, limit: summaryLimit), published: FeedDate.parse(item.date))
    }

    static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http", url.host?.isEmpty == false
        else { return nil }
        return url
    }

    struct RawItem {
        var title = ""
        var link = ""
        var guid = ""
        var summary = ""
        var date = ""
    }

    /// SAX state: which item is open and which of its fields is collecting characters.
    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [RawItem] = []
        var sawFeedRoot = false
        private var current: RawItem?
        private var field: String?
        private var buffer = ""
        private var depth = 0
        private var fieldDepth = 0
        /// Inside an entry's `author` or `source`, whose `title`/`id`/`name` belong to someone else.
        private var skipDepth: Int?

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName qName: String?, attributes: [String: String] = [:]
        ) {
            depth += 1
            let name = elementName.lowercased()
            if depth == 1 {
                sawFeedRoot = ["rss", "feed", "rdf:rdf"].contains(name)
                if !sawFeedRoot { parser.abortParsing() }
                return
            }
            if name == "item" || name == "entry" {
                current = RawItem()
                field = nil
                return
            }
            guard current != nil, field == nil, skipDepth == nil else { return }
            if name == "author" || name == "source" || name == "media:group" {
                skipDepth = depth
                return
            }
            if name == "link", let href = attributes["href"] {
                // Atom: prefer rel="alternate" (or no rel) over enclosures and replies.
                let rel = attributes["rel"]?.lowercased() ?? "alternate"
                if rel == "alternate", current?.link.isEmpty == true { current?.link = href }
                return
            }
            if Self.fields.contains(name) {
                field = name
                fieldDepth = depth
                buffer = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if field != nil { buffer += string }
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            if field != nil, let text = String(data: block, encoding: .utf8) { buffer += text }
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
        ) {
            defer { depth -= 1 }
            let name = elementName.lowercased()
            if let skip = skipDepth {
                if depth == skip { skipDepth = nil }
                return
            }
            if let open = field, depth == fieldDepth, open == name {
                store(open, buffer)
                field = nil
                buffer = ""
                return
            }
            if name == "item" || name == "entry", let item = current, field == nil {
                items.append(item)
                current = nil
            }
        }

        private static let fields: Set<String> = [
            "title", "link", "guid", "id", "description", "summary", "content", "content:encoded", "pubdate",
            "published", "updated", "dc:date",
        ]

        private func store(_ name: String, _ text: String) {
            guard var item = current else { return }
            switch name {
            case "title": item.title = text
            case "link": if item.link.isEmpty { item.link = text }
            case "guid", "id": item.guid = text
            case "description", "summary":
                if item.summary.isEmpty { item.summary = text }
            case "content", "content:encoded":
                // Full content only stands in when the feed has no summary.
                if item.summary.isEmpty { item.summary = text }
            case "pubdate", "published", "dc:date": item.date = text
            case "updated": if item.date.isEmpty { item.date = text }
            default: break
            }
            current = item
        }
    }
}

/// Markup-free, whitespace-collapsed, bounded text from feed HTML.
public enum FeedText {
    public static func plain(_ html: String, limit: Int) -> String {
        var text = html.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        // Entities may decode into tags (`&lt;p&gt;`); feed text is shown as plain text either way.
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        let lastSpace = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<lastSpace]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–",
        "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index] == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") else {
                result.append(text[index])
                index = text.index(after: index)
                continue
            }
            let name = String(text[text.index(after: index)..<semicolon])
            if let decoded = decode(name) {
                result += decoded
                index = text.index(after: semicolon)
            } else {
                result.append(text[index])
                index = text.index(after: index)
            }
        }
        return result
    }

    private static func decode(_ name: String) -> String? {
        if let value = named[name.lowercased()] { return value }
        guard name.hasPrefix("#") else { return nil }
        let digits = name.dropFirst()
        let code: UInt32?
        if digits.first == "x" || digits.first == "X" {
            code = UInt32(digits.dropFirst(), radix: 16)
        } else {
            code = UInt32(digits, radix: 10)
        }
        return code.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
    }
}

/// RFC 822 (RSS) and ISO 8601 (Atom) dates.
public enum FeedDate {
    private static let rfc822Formats = [
        "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm zzz", "EEE, dd MMM yyyy HH:mm Z",
    ]

    public static func parse(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withFullDate]
        if let date = iso.date(from: trimmed) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in rfc822Formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}
