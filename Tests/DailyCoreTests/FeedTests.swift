import Foundation
import XCTest

@testable import DailyCore

final class FeedParserTests: XCTestCase {
    func testParsesRSSItemsWithPlainTextAndRFC822Dates() throws {
        let rss = """
            <?xml version="1.0" encoding="UTF-8"?>
            <rss version="2.0"><channel><title>Channel title is not an item</title>
              <item>
                <title>Claude ships &amp; agents learn</title>
                <link>https://example.com/a?utm=x</link>
                <guid isPermaLink="false">a-1</guid>
                <description><![CDATA[<p>New <b>tool use</b> features.</p>]]></description>
                <pubDate>Tue, 01 Dec 2026 10:30:00 GMT</pubDate>
              </item>
              <item><title>No link</title><description>Plain &lt;i&gt;text&lt;/i&gt; &#8212; ok</description></item>
              <item><title>   </title><link>https://example.com/empty</link></item>
            </channel></rss>
            """
        let feed = try FeedParser.parse(Data(rss.utf8), sourceID: "s")
        XCTAssertEqual(feed.entries.count, 2)
        XCTAssertEqual(feed.skipped, 1, "an item without a title is skipped")
        let first = feed.entries[0]
        XCTAssertEqual(first.id, "s|a-1")
        XCTAssertEqual(first.title, "Claude ships & agents learn")
        XCTAssertEqual(first.summary, "New tool use features.")
        XCTAssertEqual(first.link?.absoluteString, "https://example.com/a?utm=x")
        XCTAssertEqual(first.published, Date(timeIntervalSince1970: 1_796_121_000))
        XCTAssertNil(feed.entries[1].link)
        XCTAssertEqual(feed.entries[1].id, "s|No link")
        XCTAssertEqual(feed.entries[1].summary, "Plain text — ok")
    }

    func testParsesAtomPreferringAlternateLinksAndIgnoringAuthorAndSource() throws {
        let atom = """
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Blog</title><id>urn:feed</id>
              <entry>
                <title type="html">Swift &lt;b&gt;6&lt;/b&gt; concurrency</title>
                <link rel="enclosure" href="https://cdn.example.com/a.mp3"/>
                <link href="https://blog.example.com/swift-6"/>
                <id>urn:entry:1</id>
                <author><name>Someone</name></author>
                <source><title>Other feed</title><id>urn:other</id></source>
                <updated>2026-11-30T08:00:00Z</updated>
                <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">
                  <p>Actors <em>everywhere</em>.</p></div></content>
              </entry>
            </feed>
            """
        let entry = try XCTUnwrap(try FeedParser.parse(Data(atom.utf8), sourceID: "b").entries.first)
        XCTAssertEqual(entry.title, "Swift 6 concurrency")
        XCTAssertEqual(entry.id, "b|urn:entry:1")
        XCTAssertEqual(entry.link?.absoluteString, "https://blog.example.com/swift-6")
        XCTAssertEqual(entry.summary, "Actors everywhere.")
        XCTAssertEqual(entry.published, ISO8601DateFormatter().date(from: "2026-11-30T08:00:00Z"))
    }

    func testAtomSummaryTakesPrecedenceInEitherOrder() throws {
        let atom = """
            <feed xmlns="http://www.w3.org/2005/Atom">
              <entry><title>One</title><content>Body one</content><summary>Summary one</summary></entry>
              <entry><title>Two</title><summary>Summary two</summary><content>Body two</content></entry>
              <entry><title>Three</title><summary> </summary><content>Body three</content></entry>
            </feed>
            """
        let entries = try FeedParser.parse(Data(atom.utf8), sourceID: "a").entries
        XCTAssertEqual(entries.map(\.summary), ["Summary one", "Summary two", "Body three"])
    }

    func testRSSDescriptionTakesPrecedenceOverEncodedContent() throws {
        let rss = """
            <rss xmlns:c="http://purl.org/rss/1.0/modules/content/"><channel><item>
              <title>One</title><c:encoded>Full body</c:encoded><description>Short description</description>
            </item></channel></rss>
            """
        let entries = try FeedParser.parse(Data(rss.utf8), sourceID: "r").entries
        XCTAssertEqual(entries.map(\.summary), ["Short description"])
    }

    func testNamespacePrefixesDoNotMatterButForeignElementsAreIgnored() throws {
        let atom = """
            <a:feed xmlns:a="http://www.w3.org/2005/Atom" xmlns:m="http://search.yahoo.com/mrss/">
              <a:entry><a:title>Prefixed</a:title><m:title>Not this</m:title><a:id>urn:1</a:id>
                <a:link href="https://e.example/1"/></a:entry>
            </a:feed>
            """
        let entry = try XCTUnwrap(try FeedParser.parse(Data(atom.utf8), sourceID: "p").entries.first)
        XCTAssertEqual(entry.title, "Prefixed")
        XCTAssertEqual(entry.link?.absoluteString, "https://e.example/1")
        let rss = """
            <rss xmlns:c="http://purl.org/rss/1.0/modules/content/" xmlns:d="http://purl.org/dc/elements/1.1/">
              <channel><item><title>T</title><c:encoded>Body</c:encoded><d:date>2026-11-30</d:date></item></channel>
            </rss>
            """
        let item = try XCTUnwrap(try FeedParser.parse(Data(rss.utf8), sourceID: "r").entries.first)
        XCTAssertEqual(item.summary, "Body")
        XCTAssertNotNil(item.published)
    }

    func testRelativeAtomLinksResolveAgainstXMLBase() throws {
        let atom = """
            <feed xmlns="http://www.w3.org/2005/Atom" xml:base="https://example.com/blog/">
              <entry><title>One</title><id>1</id><link href="article"/></entry>
              <entry xml:base="/news/"><title>Two</title><id>2</id><link href="item?id=2"/></entry>
            </feed>
            """
        let entries = try FeedParser.parse(Data(atom.utf8), sourceID: "a").entries
        let expected = ["https://example.com/blog/article", "https://example.com/news/item?id=2"]
        XCTAssertEqual(entries.map { $0.link?.absoluteString }, expected)
    }

    func testATruncatedFeedIsAFailedReadNotAShorterOne() {
        let truncated = "<rss><channel><item><title>One</title></item><item><title>Tw"
        XCTAssertThrowsError(try FeedParser.parse(Data(truncated.utf8), sourceID: "x")) {
            guard case .malformed = $0 as? FeedParseError else { return XCTFail("\($0)") }
        }
    }

    func testRejectsDocumentsThatAreNotFeeds() {
        XCTAssertThrowsError(try FeedParser.parse(Data("<html><body>hi</body></html>".utf8), sourceID: "x")) {
            XCTAssertEqual($0 as? FeedParseError, .notAFeed)
        }
        XCTAssertThrowsError(try FeedParser.parse(Data("not xml at all".utf8), sourceID: "x"))
    }

    func testKeepsOnlyWebLinksAndBoundsEntries() throws {
        var items = ""
        for index in 0..<60 {
            items += "<item><title>Item \(index)</title><link>javascript:alert(\(index))</link></item>"
        }
        let feed = try FeedParser.parse(Data("<rss><channel>\(items)</channel></rss>".utf8), sourceID: "x", limit: 50)
        XCTAssertEqual(feed.entries.count, 50)
        XCTAssertTrue(feed.entries.allSatisfy { $0.link == nil })
    }

    func testPlainTextCollapsesWhitespaceAndTruncatesAtAWord() {
        XCTAssertEqual(FeedText.plain("  a\n\n<br/>b  &nbsp; c ", limit: 100), "a b c")
        XCTAssertEqual(FeedText.plain("one two three four", limit: 9), "one two…")
        XCTAssertEqual(FeedText.plain("&unknown; &#x1F600; &#65;", limit: 100), "&unknown; 😀 A")
    }

    func testDates() {
        XCTAssertNotNil(FeedDate.parse("Mon, 30 Nov 2026 08:00:00 +0000"))
        XCTAssertNotNil(FeedDate.parse("30 Nov 2026 08:00:00 GMT"))
        XCTAssertNotNil(FeedDate.parse("2026-11-30T08:00:00.123Z"))
        XCTAssertNotNil(FeedDate.parse("2026-11-30"))
        XCTAssertNil(FeedDate.parse("yesterday"))
    }
}

final class FeedRankerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let news = FeedSource(id: "n", title: "News", url: URL(fileURLWithPath: "/n"))
    private let lessons = FeedSource(id: "l", title: "Lessons", url: URL(fileURLWithPath: "/l"), kind: .lesson)

    private func entry(
        _ id: String, _ title: String, hoursAgo: Double?, source: String = "n", link: String? = nil
    ) -> FeedEntry {
        FeedEntry(
            id: id, sourceID: source, title: title, link: link.flatMap(URL.init(string:)), summary: "",
            published: hoursAgo.map { now.addingTimeInterval(-$0 * 3_600) })
    }

    func testInterestsOutrankRecencyAndMatchWholeWords() {
        let ranker = FeedRanker(interests: ["Swift", "claude code"], now: now)
        let ranked = ranker.rank(
            [
                entry("fresh", "Markets move swiftly", hoursAgo: 1),
                entry("match", "What is new in Claude Code", hoursAgo: 20),
                entry("both", "Swift and Claude Code together", hoursAgo: 20),
            ], sources: [news])
        XCTAssertEqual(ranked.map(\.id), ["both", "match", "fresh"])
        XCTAssertEqual(ranked[0].matches, ["swift", "claude code"])
        XCTAssertEqual(ranked[2].matches, [], "swiftly is not the word swift")
    }

    func testLessonsDecaySlowerThanNewsAndOldItemsDrop() {
        let ranker = FeedRanker(interests: [], now: now)
        let ranked = ranker.rank(
            [
                entry("old-news", "News", hoursAgo: 24 * 7),
                entry("old-lesson", "Lesson", hoursAgo: 24 * 7, source: "l"),
                entry("ancient", "Ancient", hoursAgo: 24 * 30),
            ], sources: [news, lessons], maxAge: 14 * 86_400)
        XCTAssertEqual(ranked.map(\.id), ["old-lesson", "old-news"])
        XCTAssertEqual(ranked[0].kind, .lesson)
    }

    func testSyndicatedCopiesCollapseAndUnknownSourcesAreIgnored() {
        let ranker = FeedRanker(interests: ["agents"], now: now)
        let ranked = ranker.rank(
            [
                entry("a", "Agents", hoursAgo: 2, link: "https://www.example.com/post/?utm_source=x"),
                entry("b", "Agents", hoursAgo: 1, link: "https://example.com/post"),
                entry("c", "Elsewhere", hoursAgo: 1, source: "missing"),
            ], sources: [news])
        XCTAssertEqual(ranked.map(\.id), ["b"])
    }

    func testQueryItemsThatIdentifyAStoryAreKept() {
        let ranker = FeedRanker(interests: [], now: now)
        let ranked = ranker.rank(
            [
                entry("abc", "Video", hoursAgo: 1, link: "https://www.youtube.com/watch?v=abc&utm_medium=rss"),
                entry("xyz", "Video", hoursAgo: 2, link: "https://youtube.com/watch?v=xyz"),
                entry("abc-copy", "Video", hoursAgo: 3, link: "https://youtube.com/watch?v=abc"),
            ], sources: [news])
        XCTAssertEqual(ranked.map(\.id), ["abc", "xyz"])
    }

    func testEscapedSeparatorsAndNondefaultPortsKeepStoriesDistinct() {
        let ranker = FeedRanker(interests: [], now: now)
        let ranked = ranker.rank(
            [
                entry("encoded-query", "Story", hoursAgo: 1, link: "https://example.com/a?topic=a%26page%3D2"),
                entry("two-query-items", "Story", hoursAgo: 2, link: "https://example.com/a?topic=a&page=2"),
                entry("encoded-path", "Story", hoursAgo: 3, link: "https://example.com/a%2Fb"),
                entry("two-path-segments", "Story", hoursAgo: 4, link: "https://example.com/a/b"),
                entry("other-port", "Story", hoursAgo: 5, link: "https://example.com:8080/a/b"),
                entry("default-port-copy", "Story", hoursAgo: 6, link: "https://example.com:443/a/b"),
            ], sources: [news])
        XCTAssertEqual(
            ranked.map(\.id), ["encoded-query", "two-query-items", "encoded-path", "two-path-segments", "other-port"])
    }

    func testQueriesIgnoreTrackingAndKeepRepeatedNameOrder() {
        let ranker = FeedRanker(interests: [], now: now)
        let ranked = ranker.rank(
            [
                entry("original", "Story", hoursAgo: 1, link: "https://example.com/a?p=3&tag=one&tag=two"),
                entry("reversed", "Story", hoursAgo: 2, link: "https://example.com/a?p=3&tag=two&tag=one"),
                entry("copy", "Story", hoursAgo: 3, link: "https://example.com/a?tag=one&tag=two&p=3&%75tm_source=x"),
            ], sources: [news])
        XCTAssertEqual(ranked.map(\.id), ["original", "reversed"])
    }

    func testUnreservedEscapesNormalizeBeforeSortingRepeatedNames() {
        let ranker = FeedRanker(interests: [], now: now)
        let ranked = ranker.rank(
            [
                entry("original", "Story", hoursAgo: 1, link: "https://example.com/e?tag=one&%74ag=two&q=a"),
                entry("copy", "Story", hoursAgo: 2, link: "https://example.com/%65?q=%61&tag=one&tag=two"),
                entry("reversed", "Story", hoursAgo: 3, link: "https://example.com/e?%74ag=two&tag=one&q=a"),
                entry("raw-plus", "Story", hoursAgo: 4, link: "https://example.com/e?q=a+b"),
                entry("escaped-plus", "Story", hoursAgo: 5, link: "https://example.com/e?q=a%2Bb"),
                entry("escape-case-copy", "Story", hoursAgo: 6, link: "https://example.com/e?q=a%2bb"),
            ], sources: [news])
        XCTAssertEqual(ranked.map(\.id), ["original", "reversed", "raw-plus", "escaped-plus"])
    }

    func testRankingIsDeterministicForTies() {
        let ranker = FeedRanker(interests: [], now: now)
        let entries = [entry("b", "B", hoursAgo: nil), entry("a", "A", hoursAgo: nil)]
        XCTAssertEqual(ranker.rank(entries, sources: [news]).map(\.id), ["a", "b"])
    }

    func testInterestTermsCombineConfiguredProjectsAndTags() {
        let terms = FeedInterests.terms(
            configured: ["Claude", "claude", "  "], projectTitles: ["Daily-Workspace", "AI"],
            projectTags: ["#area/obsidian", "project", "#ml"])
        XCTAssertEqual(terms, ["claude", "daily workspace", "obsidian"])
    }

    private func activity(_ slug: String, daysAgo: Double?) -> ProjectActivity {
        let last = daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }
        return ProjectActivity(slug: slug, title: slug, path: "p/\(slug).md", lastActivity: last)
    }

    func testResumableProjectsAreIdleButNotAbandoned() {
        let projects = [
            activity("fresh", daysAgo: 1), activity("idle", daysAgo: 6), activity("idler", daysAgo: 20),
            activity("gone", daysAgo: 90), activity("unknown", daysAgo: nil),
        ]
        XCTAssertEqual(ProjectActivity.resumable(projects, now: now).map(\.slug), ["idle", "idler"])
    }
}

final class FeedStorageTests: XCTestCase {
    private func directory() throws -> WorkspaceDirectory {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("feed-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return WorkspaceDirectory(url: url)
    }

    func testDefaultsAreValidHTTPSSources() {
        let sources = FeedSettings.standard.sources
        XCTAssertFalse(sources.isEmpty)
        XCTAssertEqual(Set(sources.map(\.id)).count, sources.count)
        for source in sources {
            XCTAssertEqual(source.url.scheme, "https", source.id)
            XCTAssertNotNil(source.url.host, source.id)
        }
        XCTAssertTrue(sources.contains { $0.kind == .lesson })
    }

    func testMissingSettingsAreTheDefaultsAndBadSettingsSaySo() throws {
        let directory = try directory()
        let persistence = FeedPersistence(directory: directory)
        XCTAssertEqual(persistence.loadSettings(), FeedSettingsRead(settings: .standard, isUnreadable: false))
        try Data("{ nope".utf8).write(to: directory.feedSettingsURL)
        XCTAssertEqual(persistence.loadSettings(), FeedSettingsRead(settings: .standard, isUnreadable: true))
    }

    func testPartialSettingsKeepDefaultsAndClampValues() throws {
        let json =
            #"{"interests":["rust"],"maxAgeDays":500,"#
            + #""sources":[{"id":"x","url":"https://x.dev/feed","weight":99}]}"#
        let settings = try JSONDecoder().decode(FeedSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.interests, ["rust"])
        XCTAssertEqual(settings.maxAgeDays, 90)
        XCTAssertEqual(settings.sources.first?.title, "x")
        XCTAssertEqual(settings.sources.first?.weight, 5)
        XCTAssertEqual(settings.sources.first?.kind, .news)
        XCTAssertEqual(settings.sources.first?.enabled, true)
    }

    func testStateRoundTripsAndPrunesReadMarks() throws {
        let persistence = FeedPersistence(directory: try directory())
        let kept = FeedEntry(id: "s|1", sourceID: "s", title: "One", link: nil, summary: "", published: nil)
        let saved = FeedEntry(id: "s|9", sourceID: "s", title: "Nine", link: nil, summary: "", published: nil)
        var state = FeedState(
            cache: ["s": .init(fetchedAt: Date(timeIntervalSince1970: 1_000), entries: [kept])],
            read: ["s|1", "s|9", "s|gone"], saved: [saved])
        state.pruneRead()
        XCTAssertEqual(state.read, ["s|1", "s|9"])
        try persistence.saveState(state)
        XCTAssertEqual(try persistence.loadState(), state)
    }

    func testAMalformedSavedItemIsCorruptionNotAnEmptyList() throws {
        let directory = try directory()
        try Data(#"{"saved":[{"id":"s|1","sourceID":"s"}]}"#.utf8).write(to: directory.feedStateURL)
        XCTAssertEqual(try FeedPersistence(directory: directory).loadState(), FeedState())
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.url.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("feed-state.corrupt-") })
    }

    func testCorruptStateIsMovedAsideNotOverwritten() throws {
        let directory = try directory()
        try Data("garbage".utf8).write(to: directory.feedStateURL)
        XCTAssertEqual(try FeedPersistence(directory: directory).loadState(), FeedState())
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.url.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("feed-state.corrupt-") })
        XCTAssertFalse(names.contains("feed-state.json"))
    }
}
