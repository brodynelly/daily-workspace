import XCTest

@testable import DailyWorkspace

/// The shared Markdown block parser behind the Notes preview, Today's note preview and Assistant answers: each block
/// keeps its text as written, and nothing is read as a task or a status.
final class MarkdownBlocksTests: XCTestCase {
    func testBulletsAndNumbersBecomeItemsWithTheirDepth() {
        XCTAssertEqual(
            MarkdownBlock.parse("- Standup, 9:30 to 9:45 (Work)\n  - nested\n1. first\n2) second", frontMatter: false),
            [
                .item(marker: .bullet, text: "Standup, 9:30 to 9:45 (Work)", depth: 0),
                .item(marker: .bullet, text: "nested", depth: 1),
                .item(marker: .number("1."), text: "first", depth: 0),
                .item(marker: .number("2)"), text: "second", depth: 0),
            ])
    }

    func testFencedCodeKeepsItsLinesVerbatim() {
        let text = "Run this:\n```swift\n  let x = 1\n# not a heading\n```\nDone."
        XCTAssertEqual(
            MarkdownBlock.parse(text, frontMatter: false),
            [.paragraph("Run this:"), .code("  let x = 1\n# not a heading"), .paragraph("Done.")])
    }

    func testAnUnclosedFenceStaysCode() {
        XCTAssertEqual(MarkdownBlock.parse("```\nlet x = 1", frontMatter: false), [.code("let x = 1")])
    }

    func testConsecutiveQuoteLinesAreOneQuote() {
        XCTAssertEqual(
            MarkdownBlock.parse("> first\n>second\n\nAfter", frontMatter: false),
            [.quote("first\nsecond"), .paragraph("After")])
        XCTAssertEqual(
            MarkdownBlock.parse("Before\n> quoted", frontMatter: false),
            [
                .paragraph("Before"), .quote("quoted"),
            ])
    }

    func testHeadingsNeedASpaceAfterTheirMarks() {
        XCTAssertEqual(
            MarkdownBlock.parse("# Title\n### Third\n#tag stays text\n####### seven", frontMatter: false),
            [
                .heading(level: 1, text: "Title"), .heading(level: 3, text: "Third"),
                .paragraph("#tag stays text\n####### seven"),
            ])
    }

    func testTaskBoxesAreDrawnAsWrittenNotReadAsTasks() {
        XCTAssertEqual(
            MarkdownBlock.parse("- [ ] open\n- [x] done\n- [X] also", frontMatter: false),
            [
                .item(marker: .task(done: false), text: "open", depth: 0),
                .item(marker: .task(done: true), text: "done", depth: 0),
                .item(marker: .task(done: true), text: "also", depth: 0),
            ])
    }

    func testFrontMatterOnlyForNotes() {
        let text = "---\ntitle: x\n---\nBody"
        XCTAssertEqual(MarkdownBlock.parse(text), [.frontMatter("---\ntitle: x\n---"), .paragraph("Body")])
        XCTAssertEqual(
            MarkdownBlock.parse(text, frontMatter: false), [.rule, .paragraph("title: x"), .rule, .paragraph("Body")])
    }

    func testTodaysNotePreviewLinesBecomeBlocksWithoutReadingCheckboxesAsTasks() {
        // The first lines of a daily note, front matter already skipped (`TodayNotePreview`), as Today joins them.
        let lines = [
            "# 2026-11-26", "", "", "## Plan", "- Land the harness", "  - Nested step", "- [ ] Old box",
            "- [x] Done box", "1. First", "> Quoted", "Plain **bold** line", "#hashtag",
        ]
        XCTAssertEqual(
            MarkdownBlock.parse(lines.joined(separator: "\n"), frontMatter: false),
            [
                .heading(level: 1, text: "2026-11-26"), .heading(level: 2, text: "Plan"),
                .item(marker: .bullet, text: "Land the harness", depth: 0),
                .item(marker: .bullet, text: "Nested step", depth: 1),
                .item(marker: .task(done: false), text: "Old box", depth: 0),
                .item(marker: .task(done: true), text: "Done box", depth: 0),
                .item(marker: .number("1."), text: "First", depth: 0), .quote("Quoted"),
                .paragraph("Plain **bold** line\n#hashtag"),
            ])
    }

    func testWebLinksOnlyKeepsOnlyWebLinksActionableAsProjectsDoes() {
        let line = "See [plan](https://example.com/plan), [secret](file:///tmp/private) and [app](obsidian://open?x=1)"
        let rendered = MarkdownBlock.inline(line, webLinksOnly: true)
        XCTAssertEqual(String(rendered.characters), "See plan, secret and app")
        XCTAssertEqual(rendered.runs.compactMap { $0.link?.absoluteString }, ["https://example.com/plan"])
        XCTAssertEqual(rendered, ProjectDetailCard.renderMarkdown(line), "Note prose reads the same on both screens")
        XCTAssertEqual(
            MarkdownBlock.inline(line).runs.compactMap { $0.link?.absoluteString }.count, 3,
            "Without the option every link is kept")
    }

    func testInlineMarkdownKeepsTheWordsAndFallsBackToPlainText() {
        XCTAssertEqual(String(MarkdownBlock.inline("**bold** and `code`").characters), "bold and code")
        XCTAssertEqual(String(MarkdownBlock.inline("line one\nline two").characters), "line one\nline two")
    }

    func testLiveTextSplitsAtTheLastLineBreak() {
        XCTAssertEqual(LiveAnswerText.split("- one\n- tw").completed, "- one")
        XCTAssertEqual(LiveAnswerText.split("- one\n- tw").partial, "- tw")
        XCTAssertEqual(LiveAnswerText.split("no break").completed, "")
        XCTAssertEqual(LiveAnswerText.split("no break").partial, "no break")
        XCTAssertEqual(LiveAnswerText.split("ends\n").partial, "")
    }
}
