import Foundation

/// One public feed the Feed page reads: an RSS 2.0 or Atom document at an `https` URL.
public struct FeedSource: Codable, Hashable, Sendable, Identifiable {
    /// What a source's items are for. Lessons decay more slowly than news when ranking.
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case news, lesson
    }

    /// Stable key for read state and the cache (`simon-willison`).
    public var id: String
    public var title: String
    public var url: URL
    public var kind: Kind
    /// Multiplies every item's score; 1 is neutral.
    public var weight: Double
    public var enabled: Bool

    public init(id: String, title: String, url: URL, kind: Kind = .news, weight: Double = 1, enabled: Bool = true) {
        self.id = id
        self.title = title
        self.url = url
        self.kind = kind
        self.weight = weight
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? id
        url = try c.decode(URL.self, forKey: .url)
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .news
        weight = max(0, min(5, (try? c.decodeIfPresent(Double.self, forKey: .weight)) ?? 1))
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

/// One article, post or lesson as its feed published it. Text is plain (markup removed) and bounded.
public struct FeedEntry: Codable, Hashable, Sendable, Identifiable {
    /// `<source id>|<guid or link or title>`; stable across refreshes of the same feed.
    public var id: String
    public var sourceID: String
    public var title: String
    /// Only `http` and `https` links are kept.
    public var link: URL?
    public var summary: String
    public var published: Date?

    public init(id: String, sourceID: String, title: String, link: URL?, summary: String, published: Date?) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.link = link
        self.summary = summary
        self.published = published
    }
}

/// The Feed page's own settings, read from `feed.json` in the app folder. The file is only read; a missing file
/// means the defaults below, so a user edits it by hand to add, weight or turn off sources and to add interests.
public struct FeedSettings: Codable, Equatable, Sendable {
    public var sources: [FeedSource]
    /// Topics to rank up, in addition to the project hubs' titles and tags.
    public var interests: [String]
    /// Items older than this are not shown.
    public var maxAgeDays: Int

    public init(sources: [FeedSource], interests: [String], maxAgeDays: Int = 14) {
        self.sources = sources
        self.interests = interests
        self.maxAgeDays = maxAgeDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = FeedSettings.standard
        sources = try c.decodeIfPresent([FeedSource].self, forKey: .sources) ?? fallback.sources
        interests = (try? c.decodeIfPresent([String].self, forKey: .interests)) ?? fallback.interests
        maxAgeDays = max(1, min(90, (try? c.decodeIfPresent(Int.self, forKey: .maxAgeDays)) ?? fallback.maxAgeDays))
    }

    /// Public AI news and engineering feeds, plus Swift lessons for the app this workspace is built in.
    public static let standard = FeedSettings(
        sources: [
            source("simon-willison", "Simon Willison", "https://simonwillison.net/atom/everything/", weight: 1.3),
            source("latent-space", "Latent Space", "https://www.latent.space/feed", weight: 1.1),
            source("openai", "OpenAI News", "https://openai.com/news/rss.xml"),
            source("deepmind", "Google DeepMind", "https://deepmind.google/blog/rss.xml"),
            source("hugging-face", "Hugging Face", "https://huggingface.co/blog/feed.xml"),
            source(
                "hacker-news-ai", "Hacker News (AI)",
                "https://hnrss.org/newest?q=Claude+OR+Anthropic+OR+LLM+OR+agents&points=75", weight: 0.9),
            source("swift-by-sundell", "Swift by Sundell", "https://www.swiftbysundell.com/rss", kind: .lesson),
            source("swift-org", "Swift.org", "https://www.swift.org/atom.xml", kind: .lesson),
        ],
        interests: [
            "claude", "anthropic", "agent", "agents", "agentic", "mcp", "model context protocol", "claude code",
            "llm", "prompt", "tool use", "evals", "swift", "swiftui", "macos", "obsidian", "note-taking",
            "personal knowledge", "adhd", "productivity",
        ])

    private static func source(
        _ id: String, _ title: String, _ url: String, kind: FeedSource.Kind = .news, weight: Double = 1
    ) -> FeedSource {
        // The literals above are valid URLs; a typo fails the defaults test rather than crashing.
        FeedSource(id: id, title: title, url: URL(string: url) ?? URL(fileURLWithPath: "/"), kind: kind, weight: weight)
    }
}

/// What the app remembers between launches: the last good read of each source, which items were opened, and
/// the reading list. App-owned (`feed-state.json`); never written to the vault.
public struct FeedState: Codable, Equatable, Sendable {
    public struct CachedSource: Codable, Equatable, Sendable {
        public var fetchedAt: Date
        public var entries: [FeedEntry]

        public init(fetchedAt: Date, entries: [FeedEntry]) {
            self.fetchedAt = fetchedAt
            self.entries = entries
        }
    }

    public var cache: [String: CachedSource]
    public var read: Set<String>
    /// Saved items are kept whole, so they outlive the cache.
    public var saved: [FeedEntry]

    public init(cache: [String: CachedSource] = [:], read: Set<String> = [], saved: [FeedEntry] = []) {
        self.cache = cache
        self.read = read
        self.saved = saved
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A missing key is empty; a malformed one fails the whole read, so the file is moved aside and kept rather
        // than silently overwritten without the saved items.
        cache = try c.decodeIfPresent([String: CachedSource].self, forKey: .cache) ?? [:]
        read = try c.decodeIfPresent(Set<String>.self, forKey: .read) ?? []
        saved = try c.decodeIfPresent([FeedEntry].self, forKey: .saved) ?? []
    }

    /// Read marks for items that are no longer cached or saved are dropped, so the file stays bounded.
    public mutating func pruneRead() {
        var known = Set(saved.map(\.id))
        for source in cache.values { known.formUnion(source.entries.map(\.id)) }
        read.formIntersection(known)
    }
}
