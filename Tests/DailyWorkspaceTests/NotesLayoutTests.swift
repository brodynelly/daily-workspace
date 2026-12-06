import AppKit
import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Notes screen's layout rules: the browser's visibility, the editor's type and readable column, the browser's
/// selection, the Projects section's source states and the preview's blocks.
@MainActor
final class NotesLayoutTests: XCTestCase {
    // MARK: Editor

    func testEditorBodyIs15PointsAndHeadingsScaleFromIt() {
        XCTAssertEqual(MarkdownStyler.baseSize, 15)
        XCTAssertEqual(MarkdownStyler.baseFont.pointSize, 15)
        XCTAssertEqual(MarkdownStyler.headingSize(level: 1), 24)
        XCTAssertEqual(MarkdownStyler.headingSize(level: 2), 20)
        XCTAssertEqual(MarkdownStyler.headingSize(level: 3), 18)
        XCTAssertEqual(MarkdownStyler.headingSize(level: 6), 15)
        let sizes = (1...6).map(MarkdownStyler.headingSize(level:))
        XCTAssertEqual(sizes, sizes.sorted(by: >), "deeper headings are never larger")
    }

    func testReadableColumnCentresLinesAndKeepsAMinimumMargin() {
        XCTAssertEqual(ReadableColumn.horizontalInset(viewWidth: 1080), 200)
        XCTAssertEqual(ReadableColumn.horizontalInset(viewWidth: 680 + 48), ReadableColumn.minimumInset)
        XCTAssertEqual(ReadableColumn.horizontalInset(viewWidth: 400), ReadableColumn.minimumInset)
        XCTAssertEqual(
            ReadableColumn.horizontalInset(viewWidth: 1000, lineWidth: .greatestFiniteMagnitude),
            ReadableColumn.minimumInset)
        XCTAssertLessThanOrEqual(ReadableColumn.lineWidth + 2 * Space.s5, Metrics.readingWidth)
    }

    func testEditorTextViewCentresItsColumnAsItResizes() {
        let view = CaretTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        view.readableLineWidth = ReadableColumn.lineWidth
        view.setFrameSize(NSSize(width: 1280, height: 400))
        XCTAssertEqual(view.textContainerInset, NSSize(width: 300, height: ReadableColumn.verticalInset))
        view.setFrameSize(NSSize(width: 500, height: 400))
        XCTAssertEqual(view.textContainerInset.width, ReadableColumn.minimumInset)
    }

    // MARK: Browser

    func testBrowserFollowsTheWidthUntilThePersonChooses() {
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 1230, choice: nil, searching: false))
        XCTAssertFalse(NotesLayout.showsBrowser(pageWidth: 550, choice: nil, searching: false))
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 0, choice: nil, searching: false), "before layout")
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 550, choice: true, searching: false))
        XCTAssertFalse(NotesLayout.showsBrowser(pageWidth: 1230, choice: false, searching: false))
    }

    func testSearchAlwaysShowsTheBrowserItsResultsLiveIn() {
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 550, choice: false, searching: true))
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 550, choice: false, searching: true, previewShown: true))
    }

    func testPreviewNeedsRoomForTwoReadablePanesBeforeTheListShowsItself() {
        XCTAssertEqual(NotesLayout.browserAutoWidthWithPreview, 960)
        // 860 pt with the list would leave the editor and the preview about 170 pt each.
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 860, choice: nil, searching: false, previewShown: false))
        XCTAssertFalse(NotesLayout.showsBrowser(pageWidth: 860, choice: nil, searching: false, previewShown: true))
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 1230, choice: nil, searching: false, previewShown: true))
        XCTAssertTrue(
            NotesLayout.showsBrowser(pageWidth: 860, choice: true, searching: false, previewShown: true),
            "the Note list toggle still wins")
        XCTAssertTrue(NotesLayout.showsBrowser(pageWidth: 0, choice: nil, searching: false, previewShown: true))
    }

    func testNarrowPreviewUsesOnePane() {
        XCTAssertFalse(NotesLayout.showsSplitPreview(pageWidth: 700, browserShown: false))
        XCTAssertTrue(NotesLayout.showsSplitPreview(pageWidth: 720, browserShown: false))
        XCTAssertFalse(NotesLayout.showsSplitPreview(pageWidth: 860, browserShown: true))
        XCTAssertTrue(NotesLayout.showsSplitPreview(pageWidth: 960, browserShown: true))
    }

    func testSelectionFollowsTheOpenNoteAndKeepsTheChosenRow() {
        let today = NoteBrowserItem(section: .today, path: "03-daily/2026-11-26.md")
        let recent = NoteBrowserItem(section: .recent, path: "notes/a.md")
        let project = NoteBrowserItem(section: .project, path: "notes/a.md")
        let items = [today, recent, project]

        XCTAssertNil(NoteBrowserItem.selection(chosen: nil, openPath: nil, in: items))
        XCTAssertEqual(NoteBrowserItem.selection(chosen: nil, openPath: "notes/a.md", in: items), recent.id)
        XCTAssertEqual(NoteBrowserItem.selection(chosen: project.id, openPath: "notes/a.md", in: items), project.id)
        // The chosen row no longer shows the open note (it did not open, or another note opened since).
        XCTAssertEqual(
            NoteBrowserItem.selection(chosen: project.id, openPath: "03-daily/2026-11-26.md", in: items), today.id)
        XCTAssertNil(NoteBrowserItem.selection(chosen: nil, openPath: "elsewhere.md", in: items))
        XCTAssertNotEqual(recent.id, project.id, "a note listed twice has two distinct rows")
    }

    func testProjectsSectionKeepsEverySourceStateDistinct() {
        let now = Date()
        func observation(_ state: SourceState, hubs: [ProjectHub] = []) -> SourceObservation<[ProjectHub]> {
            SourceObservation(state: state, value: hubs, observedAt: now)
        }
        XCTAssertEqual(ProjectNotesStatus(nil)?.working, true)
        XCTAssertNil(ProjectNotesStatus(observation(.populated)))
        XCTAssertEqual(ProjectNotesStatus(observation(.empty))?.tone, .neutral)
        XCTAssertEqual(ProjectNotesStatus(observation(.partial(issues: [])))?.tone, .attention)
        XCTAssertEqual(ProjectNotesStatus(observation(.unauthorized))?.tone, .attention)
        XCTAssertEqual(
            ProjectNotesStatus(observation(.unavailable(reason: "01-projects was not found")))?.tone, .interrupted)
        let texts = [
            SourceState.empty, .partial(issues: []), .unauthorized, .unavailable(reason: "gone"), .uninitialized,
            .refused(reason: "policy"), .unsupported,
        ].compactMap { ProjectNotesStatus(observation($0))?.text }
        XCTAssertEqual(Set(texts).count, texts.count, "no two states read the same")
        XCTAssertFalse(
            ProjectNotesStatus(observation(.unauthorized))?.text.lowercased().contains("no project") ?? true,
            "an inaccessible folder is never shown as empty")
    }

    func testStatusBarCountsCharacters() {
        XCTAssertEqual(NoteStatusBar.characterCount(1), "1 character")
        XCTAssertEqual(NoteStatusBar.characterCount(0), "0 characters")
        XCTAssertEqual(NoteStatusBar.characterCount(1184), "\(1184.formatted()) characters")
    }

    // MARK: Preview

    func testPreviewParsesBlocksWithoutChangingTheirText() {
        let text = """
            ---
            type: project
            ---
            # Title

            First line
            second line

            - one
              - nested
            - [ ] open
            - [x] done
            2. second
            ```
            # not a heading
            ```
            ---
            """
        XCTAssertEqual(
            MarkdownBlock.parse(text),
            [
                .frontMatter("---\ntype: project\n---"),
                .heading(level: 1, text: "Title"),
                .paragraph("First line\nsecond line"),
                .item(marker: .bullet, text: "one", depth: 0),
                .item(marker: .bullet, text: "nested", depth: 1),
                .item(marker: .task(done: false), text: "open", depth: 0),
                .item(marker: .task(done: true), text: "done", depth: 0),
                .item(marker: .number("2."), text: "second", depth: 0),
                .code("# not a heading"),
                .rule,
            ])
    }

    func testPreviewKeepsHashTagsAsText() {
        XCTAssertEqual(MarkdownBlock.parse("#tag and more"), [.paragraph("#tag and more")])
    }
}
