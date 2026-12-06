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
}
