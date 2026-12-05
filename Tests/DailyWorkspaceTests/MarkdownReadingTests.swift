import DailyCore
import XCTest

@testable import DailyWorkspace

final class MarkdownReadingTests: XCTestCase {
    func testWikiLinksReadAsTheirNames() {
        XCTAssertEqual(MarkdownReading.readableLine("See [[01-projects/Daily Workspace]]."), "See *Daily Workspace*.")
        XCTAssertEqual(MarkdownReading.readableLine("[[Plan#Scope|the scope]]"), "*the scope*")
        XCTAssertEqual(MarkdownReading.readableLine("[[Plan.md#Scope]]"), "*Plan › Scope*")
    }

    func testEmbedsAreNamedNeverLoaded() {
        XCTAssertEqual(MarkdownReading.readableLine("![[Pasted image 2026.png]]"), "↳ Pasted image 2026.png")
    }

    func testCalloutsBecomeABoldTitleInTheQuote() {
        XCTAssertEqual(MarkdownReading.callout("> [!warning]- Careful"), "> **Careful**")
        XCTAssertEqual(MarkdownReading.callout("> [!tip]"), "> **Tip**")
        XCTAssertEqual(MarkdownReading.callout("> plain quote"), "> plain quote")
    }

    func testCommentsBlockIdsAndCodeFences() {
        let text = "Keep %%hidden%%this ^abc12\n```\n[[raw]] %%kept%%\n```"
        XCTAssertEqual(MarkdownReading.readable(text), "Keep this\n```\n[[raw]] %%kept%%\n```")
    }

    func testCommentsThatOpenOrCloseBesideText() {
        let text = "Before %% hidden\nstill hidden\n%%\nImportant visible text"
        XCTAssertEqual(MarkdownReading.readable(text), "Before \nImportant visible text")
        XCTAssertEqual(MarkdownReading.readable("%%\nblock\n%% after"), " after")
    }

    func testInlineCodeSpansStayAsWritten() {
        XCTAssertEqual(
            MarkdownReading.readableLine("Examples: `[[Note]]` and `%%comment%%`, see [[Plan]]."),
            "Examples: `[[Note]]` and `%%comment%%`, see *Plan*.")
        XCTAssertEqual(MarkdownReading.readableLine("A stray ` before [[Plan]]"), "A stray ` before *Plan*")
    }

    @MainActor
    func testTodayMailSummaryKeepsPartialReadsDistinct() {
        let issue = SourceIssue(message: "One mailbox could not be read.")
        let partial = SourceObservation<[OpenLoop]>(
            state: .partial(issues: [issue]), value: [], observedAt: Date(), lastSuccessAt: nil)
        let summary = TodayMailSection.summary(partial, mailEnabled: true)
        XCTAssertEqual(summary.count, "0+")
        XCTAssertTrue(summary.words.contains("could not be read"))

        let empty = SourceObservation<[OpenLoop]>(state: .empty, value: [], observedAt: Date(), lastSuccessAt: nil)
        XCTAssertEqual(TodayMailSection.summary(empty, mailEnabled: true).count, "0")
        XCTAssertEqual(TodayMailSection.summary(empty, mailEnabled: true).words, "flagged or unread messages")

        // Off, being read, and not allowed are three different states, never "off" for a read in progress.
        XCTAssertTrue(TodayMailSection.summary(empty, mailEnabled: false).words.hasPrefix("Mail is off"))
        XCTAssertNil(TodayMailSection.summary(empty, mailEnabled: false).count)
        XCTAssertEqual(TodayMailSection.summary(nil, mailEnabled: true, isRefreshing: true).words, "Reading…")
        let denied = SourceObservation<[OpenLoop]>(state: .unauthorized, value: [], observedAt: Date())
        XCTAssertTrue(TodayMailSection.summary(denied, mailEnabled: true).words.contains("has not allowed"))

        let gmail = SourceObservation(
            state: .populated,
            value: [
                OpenLoop(
                    authority: .gmail, nativeID: "g1", title: "Invoice", kind: "message",
                    nativeStatus: GmailOpenLoopReader.starredUnreadStatus, isDoneInSource: false, observedAt: Date())
            ], observedAt: Date())
        XCTAssertEqual(TodayMailSection.summary(empty, gmail: gmail, mailEnabled: false).count, "1")
        XCTAssertEqual(TodayMailSection.summary(empty, gmail: gmail, mailEnabled: true).count, "1")
        XCTAssertEqual(TodayMailSection.summary(nil, gmail: gmail, mailEnabled: true).count, "1+")
        let expired = SourceObservation<[OpenLoop]>(
            state: .unavailable(reason: "Google refused the saved sign-in."), value: [], observedAt: Date())
        let failed = TodayMailSection.summary(empty, gmail: expired, mailEnabled: false)
        XCTAssertNil(failed.count)
        XCTAssertTrue(failed.words.contains("Google refused"))
        XCTAssertFalse(failed.words.contains("Mail is off"))
    }
}
