import Foundation
import XCTest

@testable import DailyWorkspace

/// The Quick Panel's Markdown reading view: each construct parses to its block with the exact text as written and
/// the source line it starts on, and images and embeds stay named chips. Files live in temporary folders or
/// `Tests/Fixtures/vault`, never the real vault.
@MainActor
final class QuickPanelMarkdownDocumentTests: XCTestCase {
    private typealias Document = QuickPanelMarkdownDocument
    private typealias Block = QuickPanelMarkdownDocument.Block
    private typealias Run = QuickPanelMarkdownInline.Run

    private func blocks(_ text: String) -> [Block] {
        Document.parse(text).blocks
    }

    // MARK: Blocks

    func testFrontMatterBecomesACompactPropertiesList() {
        let text = "---\ntitle: \"Plan\"\ntags:\n  - a\n  - 'b'\nempty:\n---\n# Heading"
        XCTAssertEqual(
            blocks(text),
            [
                Block(
                    line: 0,
                    kind: .properties([
                        .init(key: "title", value: "Plan"), .init(key: "tags", value: "a, b"),
                        .init(key: "empty", value: ""),
                    ])),
                Block(line: 7, kind: .heading(level: 1, text: "Heading")),
            ])
        XCTAssertEqual(
            blocks("\u{FEFF}---\na: b\n---\n# T"),
            [
                Block(line: 0, kind: .properties([.init(key: "a", value: "b")])),
                Block(line: 3, kind: .heading(level: 1, text: "T")),
            ],
            "A byte-order mark does not hide front matter")
        XCTAssertEqual(
            blocks("---\nnever closed"),
            [Block(line: 0, kind: .rule), Block(line: 1, kind: .paragraph("never closed"))])
    }

    func testHeadingsNeedASpaceAndSetextUnderlinesCount() {
        XCTAssertEqual(
            blocks("# One\n## Two ##\n###### Six\n####### seven\n#tag line\nC# stays"),
            [
                Block(line: 0, kind: .heading(level: 1, text: "One")),
                Block(line: 1, kind: .heading(level: 2, text: "Two")),
                Block(line: 2, kind: .heading(level: 6, text: "Six")),
                Block(line: 3, kind: .paragraph("####### seven\n#tag line\nC# stays")),
            ])
        XCTAssertEqual(
            blocks("Title\n===\nSub\n---"),
            [
                Block(line: 0, kind: .heading(level: 1, text: "Title")),
                Block(line: 2, kind: .heading(level: 2, text: "Sub")),
            ])
    }

    func testParagraphsKeepTheirLineBreaksAndExactCharacters() {
        XCTAssertEqual(
            blocks("one\ntwo  \n\nthree"),
            [Block(line: 0, kind: .paragraph("one\ntwo")), Block(line: 3, kind: .paragraph("three"))])
        let exact = "café cafe\u{301} “quoted” it's -- ... <div>html</div> [^1]: note %% hidden %%"
        XCTAssertEqual(blocks(exact), [Block(line: 0, kind: .paragraph(.init(exact)))])
        XCTAssertEqual(QuickPanelMarkdownInline.plainText(exact), exact, "Unknown syntax stays text, unchanged")
        XCTAssertEqual(blocks("a\r\nb\r\n"), [Block(line: 0, kind: .paragraph("a\nb"))], "CRLF is one line break")
    }

    func testNestedBulletAndNumberedLists() {
        XCTAssertEqual(
            blocks("- a\n  - b\n    - c\n- d\n1. one\n2) two\n\t- tab\n+ plus"),
            [
                Block(line: 0, kind: .item(marker: .bullet, text: "a", depth: 0)),
                Block(line: 1, kind: .item(marker: .bullet, text: "b", depth: 1)),
                Block(line: 2, kind: .item(marker: .bullet, text: "c", depth: 2)),
                Block(line: 3, kind: .item(marker: .bullet, text: "d", depth: 0)),
                Block(line: 4, kind: .item(marker: .number("1."), text: "one", depth: 0)),
                Block(line: 5, kind: .item(marker: .number("2)"), text: "two", depth: 0)),
                Block(line: 6, kind: .item(marker: .bullet, text: "tab", depth: 1)),
                Block(line: 7, kind: .item(marker: .bullet, text: "plus", depth: 0)),
            ])
        XCTAssertEqual(
            blocks("- item\ncontinued\n\nafter"),
            [
                Block(line: 0, kind: .item(marker: .bullet, text: "item\ncontinued", depth: 0)),
                Block(line: 3, kind: .paragraph("after")),
            ])
    }

    func testCheckboxesAreDrawnAsWrittenNotReadAsTasks() {
        XCTAssertEqual(
            blocks("- [ ] open\n- [x] done\n* [X] also\n1. [ ] numbered\n- [-] other\n- [ ]").map(\.kind),
            [
                .item(marker: .task(done: false), text: "open", depth: 0),
                .item(marker: .task(done: true), text: "done", depth: 0),
                .item(marker: .task(done: true), text: "also", depth: 0),
                .item(marker: .task(done: false), text: "numbered", depth: 0),
                .item(marker: .bullet, text: "[-] other", depth: 0),
                .item(marker: .task(done: false), text: "", depth: 0),
            ])
    }

    func testQuotesAndCalloutsHoldTheirBlocksWithSourceLines() {
        let text = "> plain\n>more\n\n> [!warning] Careful\n> body **bold**\n> - item\n\n> [!TIP]-\n> folded"
        XCTAssertEqual(
            blocks(text),
            [
                Block(line: 0, kind: .quote([Block(line: 0, kind: .paragraph("plain\nmore"))])),
                Block(
                    line: 3,
                    kind: .callout(
                        .init(
                            type: "warning", title: "Careful",
                            blocks: [
                                Block(line: 4, kind: .paragraph("body **bold**")),
                                Block(line: 5, kind: .item(marker: .bullet, text: "item", depth: 0)),
                            ]))),
                Block(
                    line: 7,
                    kind: .callout(
                        .init(type: "TIP", title: "Tip", blocks: [Block(line: 8, kind: .paragraph("folded"))]))),
            ])
        let deep = String(repeating: ">", count: 50) + " deep"
        XCTAssertEqual(Document.parse(deep).blocks.count, 1, "Deep nesting is bounded, not recursed without limit")
    }

    func testFencedCodeIsVerbatimWithItsLanguageAndAnUnclosedFenceRunsToTheEnd() {
        XCTAssertEqual(
            blocks("```swift\n  let x = 1\n# not heading\n```\nafter\n~~~\nopen **not bold**"),
            [
                Block(line: 0, kind: .code(language: "swift", text: "  let x = 1\n# not heading")),
                Block(line: 4, kind: .paragraph("after")),
                Block(line: 5, kind: .code(language: "", text: "open **not bold**")),
            ])
    }

    func testPipeTablesBecomeAGridWithAlignments() {
        XCTAssertEqual(
            blocks("| A | B | C |\n|:--|--:|:-:|\n| 1 | `a|b` | x \\| y |\n| 2 |\nafter"),
            [
                Block(
                    line: 0,
                    kind: .table(
                        .init(
                            header: ["A", "B", "C"], alignments: [.leading, .trailing, .center],
                            rows: [["1", "`a|b`", "x \\| y"], ["2", "", ""]]))),
                Block(line: 4, kind: .paragraph("after")),
            ])
        XCTAssertEqual(
            QuickPanelMarkdownInline.plainText("x \\| y"), "x | y", "An escaped pipe shows as a pipe in its cell")
        XCTAssertEqual(
            blocks("a | b\n---").map(\.kind), [.heading(level: 2, text: "a | b")], "No delimiter row, no table")
    }

    func testRules() {
        XCTAssertEqual(blocks("***\n- - -\n___").map(\.kind), [.rule, .rule, .rule])
    }

    func testImagesAndEmbedsAreNamedChipsThatAreNeverLoaded() {
        XCTAssertEqual(
            blocks(
                "![[diagram.png|300]]\n![Alt text](https://example.com/y.png)\n![](images/photo.jpg)\nSee ![[clip.mp4]] here"
            ),
            [
                Block(line: 0, kind: .embed("diagram.png")),
                Block(line: 1, kind: .embed("Alt text")),
                Block(line: 2, kind: .embed("photo.jpg")),
                Block(line: 3, kind: .paragraph("See ![[clip.mp4]] here")),
            ])
        XCTAssertEqual(
            QuickPanelMarkdownInline.parse("See ![[clip.mp4]] here"),
            [Run(text: "See "), Run(text: "clip.mp4", kind: .embed), Run(text: " here")])
        XCTAssertEqual(QuickPanelMarkdownInline.embedSymbol(for: "diagram.PNG"), "photo")
        XCTAssertEqual(QuickPanelMarkdownInline.embedSymbol(for: "Other note"), "doc.text")
    }

    // MARK: Inline

    func testInlineStylesLinksWikiLinksTagsAndHighlights() throws {
        let text =
            "**bold** *it* ~~gone~~ `co*de` [link](https://example.com) [[Note|alias]] [[Plain]] #tag ==hi== \\*lit\\*"
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertEqual(
            QuickPanelMarkdownInline.parse(text),
            [
                Run(text: "bold", style: .bold), Run(text: " "), Run(text: "it", style: .italic), Run(text: " "),
                Run(text: "gone", style: .strike), Run(text: " "), Run(text: "co*de", style: .code), Run(text: " "),
                Run(text: "link", kind: .link(url)), Run(text: " "), Run(text: "alias", kind: .wiki("Note")),
                Run(text: " "), Run(text: "Plain", kind: .wiki("Plain")), Run(text: " "), Run(text: "#tag", kind: .tag),
                Run(text: " "), Run(text: "hi", style: .highlight), Run(text: " *lit*"),
            ])
        XCTAssertEqual(
            QuickPanelMarkdownInline.parse("**bold *both***"),
            [Run(text: "bold ", style: .bold), Run(text: "both", style: [.bold, .italic])])
    }

    func testOnlyWebLinksAreActionableAndBareWordsStayText() throws {
        let autolink = try XCTUnwrap(URL(string: "https://a.example/x"))
        XCTAssertEqual(
            QuickPanelMarkdownInline.parse(
                "[f](file:///etc/passwd) and <https://a.example/x> and snake_case_name and C# and #123 and #a/b-c"),
            [
                Run(text: "f", kind: .link(nil)), Run(text: " and "),
                Run(text: "https://a.example/x", kind: .link(autolink)),
                Run(text: " and snake_case_name and C# and #123 and "), Run(text: "#a/b-c", kind: .tag),
            ])
        let bare = try XCTUnwrap(URL(string: "https://example.com/a_(b)"))
        XCTAssertEqual(
            QuickPanelMarkdownInline.parse("(see https://example.com/a_(b))."),
            [Run(text: "(see "), Run(text: "https://example.com/a_(b)", kind: .link(bare)), Run(text: ").")])
    }

    func testUnclosedMarksStayPlainText() {
        let text = "**open and `tick and [[half and ==mark"
        XCTAssertEqual(QuickPanelMarkdownInline.parse(text), [Run(text: text)])
    }

    // MARK: Scroll and size

    func testScrollLineMapsToTheBlockHoldingIt() {
        let document = Document.parse("# A\n\npara\nline\n\n- x\n- y")
        XCTAssertEqual(document.blocks.map(\.line), [0, 2, 5, 6])
        XCTAssertEqual(
            [-1, 0, 1, 2, 3, 4, 5, 6, 100].map(document.blockIndex(containing:)), [0, 0, 0, 1, 1, 1, 2, 3, 3])
        XCTAssertEqual(Document.parse("").blockIndex(containing: 3), 0)
    }

    func testVeryLongNotesAreTruncatedWithANote() {
        let text = (0...Document.lineCap).map { "line \($0)" }.joined(separator: "\n")
        let document = Document.parse(text)
        XCTAssertEqual(document.lineCount, Document.lineCap + 1)
        XCTAssertEqual(document.truncatedLines, 1)
        guard case .paragraph(let shown) = document.blocks.last?.kind else { return XCTFail("Expected a paragraph") }
        XCTAssertTrue(shown.text.hasSuffix("line \(Document.lineCap - 1)"))
        XCTAssertEqual(Document.parse("short").truncatedLines, 0)
    }
}

/// A previewed file is read only after the path, the selected vault's policy, and the size and encoding checks allow
/// it, and the Files route shows it only for a Markdown row.
@MainActor
final class QuickPanelMarkdownFileTests: XCTestCase {
    private typealias Document = QuickPanelMarkdownDocument
    private typealias File = QuickPanelMarkdownFile

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick-panel-markdown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ data: Data, _ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func state(_ url: URL, vault: URL? = nil) -> File.State {
        File.read(path: url.path, vaultRoot: vault).state
    }

    func testOnlyMarkdownFileRowsShowTheRenderedDetail() {
        XCTAssertEqual(["a.md", "b.MARKDOWN", "/x/c.Md"].map(File.isMarkdown), [true, true, true])
        XCTAssertEqual(["c.txt", "d.md.txt", "md", ".md"].map(File.isMarkdown), [false, false, false, false])
        let note = QuickPanelDataRow(
            id: "file:/tmp/a.MD", title: "a.MD", detail: "/tmp/a.MD", group: "Files", action: .openFile("/tmp/a.MD"))
        let code = QuickPanelDataRow(
            id: "file:/tmp/a.swift", title: "a.swift", detail: "/tmp/a.swift", group: "Files",
            action: .openFile("/tmp/a.swift"))
        let panel = QuickPanelController()
        panel.currentRoute = .files
        panel.rows = [note, code]
        panel.selectedIndex = 0
        XCTAssertEqual(panel.markdownPreviewPath, "/tmp/a.MD")
        XCTAssertTrue(panel.showsPreview)
        panel.selectedIndex = 1
        XCTAssertNil(panel.markdownPreviewPath)
        XCTAssertFalse(panel.showsPreview)
        panel.selectedIndex = 0
        panel.currentRoute = .home
        XCTAssertNil(panel.markdownPreviewPath, "Only the Files route renders a selected note")
    }

    func testFilePreviewKeepsTheBytesExactlyIncludingAByteOrderMark() throws {
        let folder = try temporaryDirectory()
        let bytes = Data([0xEF, 0xBB, 0xBF]) + Data("# Hi\r\nthere “é”".utf8)
        guard case .text(let text) = state(try write(bytes, "note.md", in: folder)) else {
            return XCTFail("Expected the note's text")
        }
        XCTAssertTrue(text.utf8.elementsEqual(bytes))
        XCTAssertEqual(text.unicodeScalars.first, "\u{FEFF}")
        XCTAssertEqual(Document.parse(text).blocks.first?.kind, .heading(level: 1, text: "Hi"))
    }

    func testFilePreviewRefusesTooLargeNonUTF8EmptyAndNonRegularFiles() throws {
        let folder = try temporaryDirectory()
        let limit = File.maxBytes
        XCTAssertEqual(
            state(try write(Data(repeating: 0x61, count: limit + 1), "big.md", in: folder)), .tooLarge(bytes: limit + 1)
        )
        XCTAssertEqual(
            state(try write(Data(repeating: 0x61, count: limit), "edge.md", in: folder)),
            .text(String(repeating: "a", count: limit)))
        XCTAssertEqual(state(try write(Data([0x23, 0x20, 0xFF, 0xFE]), "latin.md", in: folder)), .notUTF8)
        XCTAssertEqual(state(try write(Data(), "empty.md", in: folder)), .empty)
        XCTAssertEqual(state(try write(Data(" \n\t\n".utf8), "blank.md", in: folder)), .empty)
        let directory = folder.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        XCTAssertEqual(state(link), .unreadable("It is not a regular file."))
        XCTAssertEqual(
            state(folder.appendingPathComponent("missing.md")), .unreadable("It could not be found or opened."))
        XCTAssertEqual(File.read(path: "notes/x.md", vaultRoot: nil).state, .unreadable("The path is not absolute."))
        for refused in [File.State.tooLarge(bytes: 1), .notUTF8, .excluded("x"), .unreadable("x")] {
            XCTAssertTrue(refused.isRefusal)
            XCTAssertFalse(refused.message.isEmpty)
        }
        XCTAssertEqual(File.State.notUTF8.message, "Not UTF-8, so it is not shown.")
    }

    func testFilePreviewAppliesTheVaultPolicyBeforeReadingAVaultNote() throws {
        let vault = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vault", isDirectory: true)
        let refusals: [(String, String)] = [
            ("04-archive/old.md", "the archive"), ("_private/secret.md", "a path starting with _"),
            ("templates/template.md", "templates"), ("01-projects/atlas/index-board.md", "a generated board"),
            ("00-inbox/automation/generated.md", "generated automation"),
        ]
        for (path, reason) in refusals {
            XCTAssertEqual(state(vault.appendingPathComponent(path), vault: vault), .excluded(reason), path)
        }
        guard case .text(let atlas) = state(vault.appendingPathComponent("01-projects/atlas/atlas.md"), vault: vault)
        else { return XCTFail("An in-scope note is read") }
        XCTAssertTrue(atlas.hasPrefix("---\ntype: project\n"))
    }

    func testFilePreviewRefusesSymbolicLinksIntoOrInsideTheVault() throws {
        let root = try temporaryDirectory()
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        let note = try write(Data("# Note".utf8), "notes/ok.md", in: vault)
        let archived = try write(Data("old".utf8), "04-archive/old.md", in: vault)
        let secret = try write(Data("# Outside".utf8), "secret.md", in: outside)
        let files = FileManager.default
        let inVault = vault.appendingPathComponent("notes/link.md")
        try files.createSymbolicLink(at: inVault, withDestinationURL: secret)
        let intoArchive = outside.appendingPathComponent("alias.md")
        try files.createSymbolicLink(at: intoArchive, withDestinationURL: archived)
        let linkedFolder = vault.appendingPathComponent("linked", isDirectory: true)
        try files.createSymbolicLink(at: linkedFolder, withDestinationURL: outside)

        XCTAssertEqual(state(inVault, vault: vault), .excluded("a symbolic link"))
        XCTAssertEqual(state(intoArchive, vault: vault), .excluded("the archive"))
        XCTAssertEqual(
            state(linkedFolder.appendingPathComponent("secret.md"), vault: vault), .excluded("a symbolic link"))
        XCTAssertEqual(state(note, vault: vault), .text("# Note"))
        XCTAssertEqual(state(secret, vault: vault), .text("# Outside"), "A file outside the vault has no vault policy")
    }

    func testCachedReadStandsOnlyWhileTheFileIsUnchangedAndAllowed() throws {
        let folder = try temporaryDirectory()
        let url = try write(Data("one".utf8), "note.md", in: folder)
        let first = File.read(path: url.path, vaultRoot: nil)
        XCTAssertEqual(first.state, .text("one"))
        let modified = try XCTUnwrap(first.modified)
        let cached = File.Read(state: .text("cached"), modified: modified)
        XCTAssertEqual(File.load(path: url.path, vaultRoot: nil, cached: cached).state, .text("cached"))
        try FileManager.default.setAttributes(
            [.modificationDate: modified.addingTimeInterval(-3_600)], ofItemAtPath: url.path)
        XCTAssertEqual(File.load(path: url.path, vaultRoot: nil, cached: cached).state, .text("one"))
        let vault = try temporaryDirectory()
        let excluded = try write(Data("x".utf8), "_private/x.md", in: vault)
        let stale = File.Read(state: .text("x"), modified: Date())
        XCTAssertEqual(
            File.load(path: excluded.path, vaultRoot: vault, cached: stale).state, .excluded("a path starting with _"))
    }
}
