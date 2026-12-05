import Foundation
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// The Markdown reading view's limits: pathological notes parse in bounded time, thousands of inline embeds render
/// as one flat `Text`, tables are capped, keyboard scroll targets land inside tall blocks, a note with nothing to
/// draw says so, and a previewed file is checked again through its open descriptor. Files live in temporary folders
/// or `Tests/Fixtures/vault`, never the real vault.
@MainActor
final class QuickPanelMarkdownLimitsTests: XCTestCase {
    private typealias Document = QuickPanelMarkdownDocument
    private typealias Table = QuickPanelMarkdownDocument.Table
    private typealias Run = QuickPanelMarkdownInline.Run

    private func render(_ view: some View) -> NSImage? {
        let renderer = ImageRenderer(content: view.frame(width: 420, height: 320).environment(\.colorScheme, .dark))
        renderer.scale = 1
        return renderer.nsImage
    }

    /// The fastest of three parses, in seconds.
    private func parseTime(_ text: String) -> TimeInterval {
        (0..<3).map { _ in
            let start = Date()
            _ = Document.parse(text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    // MARK: Embeds

    func testThousandsOfInlineEmbedsRenderAsOneFlatTextWithoutNesting() {
        let runs = (0..<5_000).flatMap { index in [Run(text: "n\(index).png", kind: .embed), Run(text: " ")] }
        let attributed = QuickPanelMarkdownInline.attributed(runs)
        XCTAssertEqual(attributed.runs.count, 10_000, "Each run is one attributed run in one flat string")
        XCTAssertTrue(String(attributed.characters).contains("\(QuickPanelMarkdownInline.embedGlyph)\u{2009}n0.png"))
        XCTAssertNotNil(render(Text(attributed)))

        // Embed-only lines join an open paragraph: about 1,100 of them crashed the old nested `Text` build.
        let note = "Gallery\n" + (0..<1_100).map { "![[n\($0).png]]" }.joined(separator: "\n")
        let document = Document.parse(note)
        guard case .paragraph(let text) = document.blocks.first?.kind, document.blocks.count == 1 else {
            return XCTFail("Expected one paragraph")
        }
        XCTAssertEqual(text.runs.filter { $0.kind == .embed }.count, 1_100)
        XCTAssertNotNil(render(QuickPanelMarkdownDocumentView(text: note)))
        XCTAssertNotNil(render(QuickPanelMarkdownBlockView(block: document.blocks[0])))
    }

    // MARK: Pathological input

    func testPathologicalLinesParseInBoundedTime() {
        let size = 256 * 1024
        func filled(_ unit: String) -> String {
            String(repeating: unit, count: size / unit.count)
        }
        let lines: [(String, String)] = [
            ("URL with closing parens", "https://a.b/" + String(repeating: ")", count: size)),
            ("URL with opening parens", "https://a.b/" + String(repeating: "(", count: size)),
            ("unclosed bold", filled("**a ")), ("unclosed italic", filled("*a ")), ("unclosed code", filled("`a ")),
            ("unclosed strike", filled("~~a ")), ("unclosed highlight", filled("==a ")),
            ("unclosed underscores", filled("_a ")), ("open brackets", filled("[")),
            ("open wiki links", filled("[[a ")),
            ("open embeds", filled("![[a ")), ("open links", filled("[a](")), ("open images", filled("![a](b ")),
            ("open autolinks", filled("<https://a ")), ("escapes", filled("\\")), ("tags", filled("#a ")),
            ("pipes", filled("|")), ("mixed", filled("**a *b `c [d ==e ~~f [[g ![h <https:// _i ")),
        ]
        for (name, line) in lines {
            XCTAssertLessThan(parseTime(line), 0.2, name)
        }
        let paragraph = (0..<5_000).map { _ in "**a *b `c [d ==e ~~f [[g ![h <https:// _i" }.joined(separator: "\n")
        XCTAssertLessThan(parseTime(paragraph), 0.2, "A 5,000-line paragraph of unclosed marks")
    }

    func testInlineParsingStopsAtItsLimitAndKeepsTheRestAsPlainText() {
        let head = String(repeating: "a", count: QuickPanelMarkdownInline.limit)
        let runs = QuickPanelMarkdownInline.parse(head + "**not bold**")
        XCTAssertEqual(runs, [Run(text: head + "**not bold**")])
        let cut = String(repeating: "a", count: QuickPanelMarkdownInline.limit - 2) + "**b** c"
        XCTAssertEqual(QuickPanelMarkdownInline.parse(cut), [Run(text: cut)], "A mark cut by the limit stays text")
    }

    // MARK: Tables

    func testTablesAreCappedInColumnsAndRowsWithATruncatedNote() {
        // About 10 KB: a 1,000-column header and 1,000 one-pipe rows were about a million cells before the caps.
        let header = "|" + (0..<1_000).map { "c\($0)|" }.joined()
        let delimiter = "|" + String(repeating: "-|", count: 1_000)
        let text = ([header, delimiter] + Array(repeating: "|", count: 1_000)).joined(separator: "\n")
        XCTAssertLessThan(parseTime(text), 0.2)
        guard case .table(let table) = Document.parse(text).blocks.first?.kind else {
            return XCTFail("Expected a table")
        }
        XCTAssertEqual(table.header.count, Table.maxColumns)
        XCTAssertEqual(table.alignments.count, Table.maxColumns)
        XCTAssertEqual(table.rows.count, Table.maxRows)
        XCTAssertTrue(table.rows.allSatisfy { $0.count == Table.maxColumns }, "Rows are fitted to the shown columns")
        XCTAssertEqual(table.hiddenColumns, 980)
        XCTAssertEqual(table.hiddenRows, 800)
        XCTAssertEqual(
            QuickPanelMarkdownTableView.truncationNote(table),
            "Truncated: 800 more rows and 980 more columns not shown.")
        XCTAssertEqual(Document.parse(text).blocks.count, 1, "Rows past the cap stay in the table, not text")
        XCTAssertNotNil(render(QuickPanelMarkdownTableView(table: table, line: 0)))

        let small = Table(header: ["A"], alignments: [.leading], rows: [["1"]])
        XCTAssertNil(QuickPanelMarkdownTableView.truncationNote(small))
        let one = Table(header: ["A"], alignments: [.leading], rows: [], hiddenColumns: 1, hiddenRows: 0)
        XCTAssertEqual(QuickPanelMarkdownTableView.truncationNote(one), "Truncated: 1 more column not shown.")
    }

    // MARK: Scroll anchors

    func testAnchorsLandInsideCodeTablesAndQuotesWithCRLFAndFrontMatter() throws {
        let text = [
            "---", "a: b", "---", "# T", "```", "x", "y", "```", "| A |", "|---|", "| 1 |", "| 2 |", "> q", "> - i",
            "> - j",
        ].joined(separator: "\r\n")
        let document = Document.parse(text)
        XCTAssertEqual(document.blocks.map(\.line), [0, 3, 4, 8, 12])
        XCTAssertEqual(document.anchors.map(\.line), [0, 3, 4, 5, 6, 8, 10, 11, 12, 13, 14])
        XCTAssertEqual(document.anchors.map(\.top), [0, 3, 4, 4, 4, 8, 8, 8, 12, 12, 12])
        let lines = [-1, 0, 1, 3, 5, 6, 7, 9, 11, 13, 100]
        XCTAssertEqual(lines.map { document.anchor(containing: $0)?.line }, [0, 0, 0, 3, 5, 6, 6, 8, 11, 13, 14])
        XCTAssertEqual(lines.map(document.blockIndex(containing:)), [0, 0, 0, 1, 2, 2, 2, 3, 3, 4, 4])

        XCTAssertEqual(Document.parse("> > a\n> > b").anchors.map(\.line), [0], "A nested quote shares its line")
        XCTAssertEqual(Document.parse("> [!note] T\n> one\n>\n> two").anchors.map(\.line), [0, 1, 3])
    }

    func testAnUnclosedFenceScrollsLineByLine() {
        let text = "intro\n```\n" + (0..<4_000).map { "line \($0)" }.joined(separator: "\n")
        let document = Document.parse(text)
        XCTAssertEqual(document.blocks.map(\.line), [0, 1])
        XCTAssertEqual(document.anchors.count, 4_002)
        XCTAssertEqual(document.anchor(containing: 2_500), .init(line: 2_500, top: 1))
        XCTAssertEqual(document.anchor(containing: 1), .init(line: 1, top: 1))
    }

    func testAnchorsAndTopLevelLinesAreStrictlyIncreasing() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vault/01-projects/atlas/atlas.md")
        let mixed = [
            try String(contentsOf: fixture, encoding: .utf8),
            "para\n- a\n  ```\n  code\n  ```\n- b\ncontinued\n\nafter\n===\n> [!tip]\n> - x\n> > y\n| a | b |\n|---|---|\n|1|2|",
            "- a\n\n  indented\n![[x.png]]\n***\n1. one\n   1. two\n~~~\nopen",
        ]
        for text in mixed {
            let document = Document.parse(text)
            XCTAssertEqual(document.blocks.map(\.line), document.blocks.map(\.line).sorted(), text)
            XCTAssertEqual(Set(document.blocks.map(\.line)).count, document.blocks.count, "Distinct block ids")
            XCTAssertEqual(Set(document.anchors.map(\.line)).count, document.anchors.count, "Distinct anchor ids")
            XCTAssertEqual(document.anchors.map(\.line), document.anchors.map(\.line).sorted())
        }
    }

    // MARK: Empty

    func testTextWithNothingToDrawIsEmptyNotBlank() {
        for text in ["\u{FEFF}", "---\n---", "\n\n  \n", "", "\u{FEFF}---\r\n---\r\n"] {
            let document = Document.parse(text)
            XCTAssertTrue(document.isEmpty, text.debugDescription)
            XCTAssertNil(document.anchor(containing: 0))
        }
        XCTAssertFalse(Document.parse("x").isEmpty)
        let cut = String(repeating: "\n", count: Document.lineCap) + "late"
        XCTAssertFalse(Document.parse(cut).isEmpty, "A note cut before its text shows the truncated note")
        XCTAssertNotNil(render(QuickPanelMarkdownDocumentView(text: "---\n---")))
    }

    // MARK: Open descriptor

    func testTheOpenDescriptorsRealPathIsCheckedAgainBeforeReading() throws {
        let vault = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vault", isDirectory: true)
        let archived = vault.appendingPathComponent("04-archive/old.md")
        XCTAssertEqual(QuickPanelMarkdownFile.contents(of: archived, vaultRoot: vault), .excluded("the archive"))
        guard case .text = QuickPanelMarkdownFile.contents(of: archived, vaultRoot: nil) else {
            return XCTFail("Without a vault there is no vault policy")
        }
        let note = vault.appendingPathComponent("01-projects/atlas/atlas.md")
        guard case .text = QuickPanelMarkdownFile.contents(of: note, vaultRoot: vault) else {
            return XCTFail("An in-scope note is read")
        }

        // A vault reached through `/private` (as temporary folders are) still matches its own real path.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick-panel-markdown-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let secret = root.appendingPathComponent("_private/x.md")
        try FileManager.default.createDirectory(
            at: secret.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: secret)
        XCTAssertEqual(
            QuickPanelMarkdownFile.contents(of: secret.resolvingSymlinksInPath(), vaultRoot: root),
            .excluded("a path starting with _"))
    }
}
