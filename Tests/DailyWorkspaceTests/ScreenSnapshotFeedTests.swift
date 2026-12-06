import DailyCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class ScreenSnapshotFeedTests: XCTestCase {
    func testPopulatedFixtureAndRowActionsSurviveReloadWithoutNetwork() throws {
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        try SnapshotFeed.seed(in: directory)
        let persistence = FeedPersistence(directory: directory)
        let fetcher = FakeFeedFetcher()
        let feed = FeedStore(fetcher: fetcher, persistence: persistence)
        XCTAssertEqual(feed.ranked.count, 2)
        XCTAssertFalse(feed.needsRefresh)
        let story = try XCTUnwrap(feed.ranked.first(where: { $0.id == "engineering|1" })?.entry)
        XCTAssertFalse(feed.isSaved(story))
        feed.toggleSaved(story)
        feed.markRead(story)
        let reloaded = FeedStore(fetcher: fetcher, persistence: persistence)
        XCTAssertTrue(reloaded.isSaved(story))
        XCTAssertTrue(reloaded.read.contains(story.id))
        reloaded.toggleSaved(story)
        XCTAssertFalse(reloaded.isSaved(story))
        XCTAssertTrue(fetcher.requested.isEmpty)
    }
}
