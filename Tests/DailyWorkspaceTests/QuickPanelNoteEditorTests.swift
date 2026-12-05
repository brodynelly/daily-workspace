import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

private func range(_ location: Int, _ length: Int = 0) -> NSRange { NSRange(location: location, length: length) }

private typealias Saver = @MainActor (QuickPanelNoteDocument.Snapshot) async -> QuickPanelNoteDocument.SaveOutcome

/// Texts with the caret marked `‸` or a selection marked `«…»`.
private enum Marked {
    static func unmark(_ marked: String) -> (String, NSRange) {
        let source = NSMutableString(string: marked)
        let caret = source.range(of: "‸")
        let open = caret.location != NSNotFound ? caret : source.range(of: "«")
        source.deleteCharacters(in: open)
        let close = caret.location != NSNotFound ? open : source.range(of: "»")
        if caret.location == NSNotFound { source.deleteCharacters(in: close) }
        return (source as String, NSRange(location: open.location, length: close.location - open.location))
    }

    static func mark(_ text: String, _ selection: NSRange) -> String {
        let source = NSMutableString(string: text)
        source.insert(selection.length == 0 ? "‸" : "»", at: NSMaxRange(selection))
        if selection.length > 0 { source.insert("«", at: selection.location) }
        return source as String
    }

    /// Runs `edit` on a marked text and returns the result marked the same way (nil when there is no edit).
    static func edit(_ marked: String, _ edit: (String, NSRange) -> QuickPanelNoteChange?) -> String? {
        let (text, selection) = unmark(marked)
        return edit(text, selection).map { change in
            let (result, after) = change.applied(to: text)
            return mark(result, after)
        }
    }
}

/// The note popup's pure editing logic: text and selection in, text and selection out.
@MainActor
final class QuickPanelNoteEditorTests: XCTestCase {
    private func edit(_ marked: String, _ edit: (String, NSRange) -> QuickPanelNoteChange?) -> String? {
        Marked.edit(marked, edit)
    }

    private func inline(_ style: QuickPanelNoteFormat.Inline, _ marked: String) -> String? {
        edit(marked) { QuickPanelNoteFormat.toggle(style, in: $0, selection: $1) }
    }

    private func line(_ style: QuickPanelNoteFormat.Line, _ marked: String) -> String? {
        edit(marked) { QuickPanelNoteFormat.toggle(style, in: $0, selection: $1) }
    }

    func testInlineTogglesWrapUnwrapAndNest() {
        XCTAssertEqual(inline(.bold, "make it «bold»"), "make it **«bold»**")
        XCTAssertEqual(inline(.bold, "make it **«bold»**"), "make it «bold»")
        XCTAssertEqual(inline(.bold, "a «**b**» c"), "a «b» c", "marks selected with the word are removed too")
        XCTAssertEqual(inline(.bold, "a‸b"), "a**‸**b")
        XCTAssertEqual(inline(.bold, "a**‸**b"), "a‸b")
        XCTAssertEqual(inline(.code, "‸"), "`‸`")
        XCTAssertEqual(inline(.italic, "**«word»**"), "***«word»***")
        XCTAssertEqual(inline(.italic, "***«word»***"), "**«word»**")
        XCTAssertEqual(inline(.bold, "***«word»***"), "*«word»*")
        XCTAssertEqual(inline(.strike, "«one »two"), "~~«one»~~ two", "trailing spaces stay outside the marks")
        XCTAssertEqual(inline(.code, "x «y»"), "x `«y»`")
        XCTAssertEqual(inline(.code, "«a\nb»"), "```\n«a\nb»\n```")
    }

    func testLinkWrapsTextUsesAURLAsTargetAndUnwraps() {
        func link(_ marked: String) -> String? {
            edit(marked) { QuickPanelNoteFormat.toggleLink(in: $0, selection: $1) }
        }
        XCTAssertEqual(link("see «docs»"), "see [docs](‸)")
        XCTAssertEqual(link("«https://x.dev»"), "[‸](https://x.dev)")
        XCTAssertEqual(link("‸"), "[‸]()")
        XCTAssertEqual(link("«[docs](https://x.dev)»"), "«docs»")
    }

    func testLineTogglesCoverSelectedLinesAndKeepTheCaretInItsText() {
        XCTAssertEqual(line(.bullet, "first\nsec‸ond"), "first\n- sec‸ond")
        XCTAssertEqual(line(.bullet, "first\n- sec‸ond"), "first\nsec‸ond")
        XCTAssertEqual(line(.checklist, "«a\n\nb\nc»"), "- [ ] «a\n\n- [ ] b\n- [ ] c»", "blank lines are skipped")
        XCTAssertEqual(line(.numbered, "«a\n\nb\nc»"), "1. «a\n\n2. b\n3. c»")
        XCTAssertEqual(line(.quote, "  - i‸tem"), "  > i‸tem", "another marker is replaced, indentation kept")
        XCTAssertEqual(line(.bullet, "«one\r\n»two\r\n"), "- «one\r\n»two\r\n", "CRLF and the next line stay")
        var marked = "Title‸"
        var seen: [String] = []
        for _ in 0..<4 {
            marked = edit(marked) { QuickPanelNoteFormat.cycleHeading(in: $0, selection: $1) } ?? ""
            seen.append(marked)
        }
        XCTAssertEqual(seen, ["# Title‸", "## Title‸", "### Title‸", "Title‸"])
    }

    func testSlashOpensAtLineStartsAndAfterSpacesAndFiltersByWord() {
        XCTAssertTrue(QuickPanelNoteSlash.opens(in: "", at: 0))
        XCTAssertTrue(QuickPanelNoteSlash.opens(in: "a\n", at: 2))
        XCTAssertTrue(QuickPanelNoteSlash.opens(in: "a ", at: 2))
        XCTAssertFalse(QuickPanelNoteSlash.opens(in: "and/or", at: 3))
        XCTAssertEqual(QuickPanelNoteSlashCommand.matching("h1"), [.heading1])
        XCTAssertEqual(QuickPanelNoteSlashCommand.matching("todo"), [.checklist])
        XCTAssertEqual(QuickPanelNoteSlashCommand.matching("head"), [.heading1, .heading2, .heading3])
        XCTAssertEqual(QuickPanelNoteSlashCommand.matching("codeb"), [.codeBlock])
        XCTAssertEqual(QuickPanelNoteSlashCommand.matching("").count, QuickPanelNoteSlashCommand.allCases.count)
        XCTAssertTrue(QuickPanelNoteSlashCommand.matching("zzz").isEmpty)
    }

    func testSlashSnippetsReplaceTheQueryAndPlaceTheCaret() {
        func run(_ command: QuickPanelNoteSlashCommand, _ marked: String) -> String? {
            let utc = TimeZone(identifier: "UTC") ?? .current
            let now = Date(timeIntervalSince1970: 1_764_892_800 + 9 * 3600 + 5 * 60)  // 2025-12-05 09:05 UTC
            return edit(marked) { text, caret in
                let before = NSRange(location: 0, length: caret.location)
                let slash = (text as NSString).range(of: "/", options: .backwards, range: before).location
                return QuickPanelNoteSlash.apply(
                    command, in: text, slash: slash, caret: caret.location, now: now, timeZone: utc)
            }
        }
        XCTAssertEqual(run(.heading2, "/h2‸"), "## ‸")
        XCTAssertEqual(run(.checklist, "buy /todo‸"), "buy \n- [ ] ‸")
        XCTAssertEqual(run(.date, "due /date‸"), "due 2025-12-05‸")
        XCTAssertEqual(run(.time, "/ti‸"), "09:05‸")
        XCTAssertEqual(run(.codeBlock, "/code‸"), "```\n‸\n```")
        XCTAssertEqual(run(.link, "see /link‸"), "see [‸]()")
        XCTAssertEqual(
            run(.divider, "text\n/hr‸"), "text\n\n---\n‸", "a blank line keeps `text` from becoming a heading")
        XCTAssertEqual(run(.table, "/table‸"), "| Column | Column |\n| --- | --- |\n| ‸ |  |")
        XCTAssertEqual(run(.codeBlock, "/code‸tail\r\n"), "```\r\n‸\r\n```\r\ntail\r\n", "CRLF notes get CRLF")
    }

    func testReturnContinuesListsAndAnEmptyItemEndsThem() {
        func enter(_ marked: String) -> String? {
            edit(marked) { QuickPanelNoteList.continuation(in: $0, selection: $1) }
        }
        XCTAssertEqual(enter("- milk‸"), "- milk\n- ‸")
        XCTAssertEqual(enter("  * a‸"), "  * a\n  * ‸")
        XCTAssertEqual(enter("9. nine‸"), "9. nine\n10. ‸")
        XCTAssertEqual(enter("- [x] done‸"), "- [x] done\n- [ ] ‸")
        XCTAssertEqual(enter("- split‸ here"), "- split\n- ‸ here")
        XCTAssertEqual(enter("a\n- ‸"), "a\n‸")
        XCTAssertEqual(enter("- [ ] ‸"), "‸")
        XCTAssertEqual(enter("- a‸\r\n"), "- a\r\n- ‸\r\n")
        XCTAssertNil(enter("plain‸"))
        XCTAssertNil(enter("-‸ a"), "a caret inside the marker is an ordinary line break")
        XCTAssertNil(enter("- «a»"))
    }

    /// A click toggles exactly the boxes the styler draws: in quotes too, never in fenced code or front matter.
    func testCheckboxClickTogglesOnlyTheDrawnBox() {
        func click(_ text: String, _ index: Int) -> QuickPanelNoteChange? {
            QuickPanelNoteList.toggleCheckbox(in: text, at: index, selection: range(0))
        }
        let text = "- [ ] task\n- [x] done"
        XCTAssertEqual(click(text, 3), QuickPanelNoteChange(range: range(3, 1), replacement: "x", selection: range(0)))
        XCTAssertEqual(click(text, 13)?.replacement, " ")
        XCTAssertNil(click(text, 7))
        XCTAssertNil(click("[ ] not a list", 1))
        XCTAssertEqual(click("> - [ ] quoted", 5)?.range, range(5, 1))
        XCTAssertNil(click("```\n- [ ] code\n```", 6))
        XCTAssertNil(click("---\n- [ ] yaml\n---\n", 6))
    }

    func testCountsPhaseLabelAndOwnerShortcuts() {
        let counts = QuickPanelNoteCounts("# Title\n- [ ] buy milk\n")
        XCTAssertEqual([counts.words, counts.characters], [3, 23], "Markdown marks are not words")
        XCTAssertEqual(QuickPanelNoteCounts("one").label, "1 word · 3 characters")
        func label(_ phase: QuickPanelNoteDocument.Phase, dirty: Bool) -> String {
            QuickPanelNotePhaseLabel.label(phase: phase, isDirty: dirty, isNew: false).text
        }
        XCTAssertEqual(label(.idle, dirty: false), "")
        XCTAssertEqual(label(.idle, dirty: true), "Edited")
        XCTAssertEqual(label(.saving, dirty: true), "Saving…")
        XCTAssertEqual(label(.saved(Date()), dirty: false), "Saved")
        XCTAssertEqual(label(.saved(Date()), dirty: true), "Edited", "Saved only while nothing was typed since")
        XCTAssertEqual(label(.conflict("Changed on disk"), dirty: true), "Changed on disk")
        XCTAssertTrue(QuickPanelNotePhaseLabel.label(phase: .failed("x"), isDirty: true, isNew: false).isError)
        XCTAssertTrue(QuickPanelNoteShortcut.matches("⇧⌘R", key: "r", modifiers: [.command, .shift]))
        XCTAssertFalse(QuickPanelNoteShortcut.matches("⇧⌘R", key: "r", modifiers: [.command]))
        XCTAssertFalse(QuickPanelNoteShortcut.matches("R", key: "r", modifiers: []), "plain typing is never taken")
    }

    func testSpansStyleMarkdownButNotInsideCode() {
        let text =
            "# Title\nsome **bold** and `co**de**`\n```\n**not bold**\n```\n[site](https://x.dev)\n"
            + "- [x] shipped\n- [ ] next\n1. one\n> quoted"
        let spans = QuickPanelNoteMarkdown.spans(in: text)
        func ranges(_ kind: QuickPanelNoteMarkdown.Kind) -> [String] {
            spans.filter { $0.kind == kind }.map { (text as NSString).substring(with: $0.range) }
        }
        XCTAssertEqual(ranges(.heading(1)), ["# Title"])
        XCTAssertEqual(ranges(.bold), ["bold"], "bold inside inline code or a fence is not styled")
        XCTAssertEqual(ranges(.code), ["co**de**"])
        XCTAssertEqual(ranges(.codeBlock), ["```\n**not bold**\n```"])
        XCTAssertEqual(ranges(.link), ["site"])
        XCTAssertEqual(ranges(.url), ["https://x.dev"])
        XCTAssertTrue(ranges(.marker).contains("#"))
        XCTAssertEqual(ranges(.bullet), ["-", "-", "1."])
        XCTAssertEqual(ranges(.checkbox(checked: true)), ["[x]"])
        XCTAssertEqual(ranges(.checkbox(checked: false)), ["[ ]"])
        XCTAssertEqual(ranges(.done), ["shipped"])
        XCTAssertEqual(ranges(.quote), ["> quoted"])
    }
}

/// The editor model: byte-exact loading, helper edits and undo, owner text changes and restyling.
@MainActor
final class QuickPanelNoteEditorModelTests: XCTestCase {
    private var windows: [NSWindow] = []

    private func note(
        _ text: String, cursor: Int = 0, kind: QuickPanelNoteDocument.Kind = .note, location: String = "a.md",
        isNew: Bool = false, save: @escaping Saver = { _ in .saved(location: nil) }
    ) -> QuickPanelNoteDocument {
        QuickPanelNoteDocument(
            kind: kind, title: "T", location: location, text: text, initialCursor: cursor, isNew: isNew, save: save)
    }

    /// Puts the editor in an offscreen window and focuses the body; returns its undo history, grouped by hand.
    private func mount(_ editor: QuickPanelNoteEditor, groupsByEvent: Bool = false) -> UndoManager {
        let undo = editor.undoHistory
        undo.groupsByEvent = groupsByEvent
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [], backing: .buffered, defer: true)
        window.contentView = editor.scrollView
        windows.append(window)
        editor.focusBody()
        return undo
    }

    private func grouped(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        body()
    }

    /// Loading and styling never change a character: CRLF, trailing spaces, straight quotes, `--`, tabs and a
    /// leading byte-order mark come back byte for byte. The caret starts clamped and off surrogate pairs.
    func testLoadingAndStylingKeepEveryByte() throws {
        let text =
            "\u{FEFF}---\r\ntitle: \"x\"\r\n---\r\n# Head  \r\n\"quoted\" -- 'single'\t\r\n- [ ] **b** `c`\r\n```\r\nx\r\n```"
        let document = note(text)
        let view = QuickPanelNoteEditor(document: document).textView
        QuickPanelNoteStyler.apply(to: try XCTUnwrap(view.textStorage))
        XCTAssertEqual(Array(view.string.utf8), Array(text.utf8))
        XCTAssertEqual(Array(document.text.utf8), Array(text.utf8))
        XCTAssertFalse(document.isDirty)
        let substitutions = [
            view.isAutomaticQuoteSubstitutionEnabled, view.isAutomaticDashSubstitutionEnabled,
            view.isAutomaticTextReplacementEnabled, view.isAutomaticSpellingCorrectionEnabled,
            view.isAutomaticLinkDetectionEnabled, view.isRichText, view.smartInsertDeleteEnabled,
            view.inlinePredictionType != .no,
        ]
        XCTAssertEqual(substitutions, Array(repeating: false, count: 8))
        func cursor(_ text: String, _ offset: Int) -> Int {
            QuickPanelNoteEditor(document: note(text, cursor: offset)).textView.selectedRange().location
        }
        XCTAssertEqual([cursor("hello", 3), cursor("hello", 99), cursor("hello", -4), cursor("a😀b", 2)], [3, 5, 0, 1])
    }

    func testHelperEditsAndLineBreaksReachTheDocumentAndUndo() {
        let document = note("word")
        let editor = QuickPanelNoteEditor(document: document)
        let undo = mount(editor)
        editor.textView.setSelectedRange(range(0, 4))
        grouped(undo) { editor.perform(.bold) }
        XCTAssertEqual(document.text, "**word**")
        XCTAssertTrue(document.isDirty)
        undo.undo()
        XCTAssertEqual(document.text, "word")
        editor.textView.setSelectedRange(range(4))
        grouped(undo) { editor.textView.insertLineBreak(nil) }
        grouped(undo) { editor.textView.insertNewlineIgnoringFieldEditor(nil) }
        XCTAssertEqual(document.text, "word\n\n", "⌃Return and ⌥Return insert the note's own break, never U+2028")
    }

    func testDiffReplacesOnlyTheChangedSpanAndMapsTheSelection() {
        let change = QuickPanelNoteDiff.change(from: "# Id\nbody", to: "# Idea\nbody", selection: range(7))
        XCTAssertEqual(change, QuickPanelNoteChange(range: range(4), replacement: "ea", selection: range(9)))
        // A changed emoji is replaced whole, never half a surrogate pair.
        let emoji = QuickPanelNoteDiff.change(from: "a😀b", to: "a😁b", selection: range(0))
        XCTAssertEqual([emoji.range], [range(1, 2)])
        XCTAssertEqual(emoji.replacement, "😁")
        XCTAssertEqual(QuickPanelNoteDiff.change(from: "x\r\ny", to: "", selection: range(4)).selection, range(0))
        XCTAssertFalse(QuickPanelNoteEditor.sameText("é", "e\u{301}"), "equivalent text with other bytes differs")
    }

    /// The owner rewrites a new note's `# title` line as the title is typed: the body caret moves with its text and
    /// the undo history survives (notes' change request for daily-workspace-6be6).
    func testOwnerHeadingRewriteBeforeTheCaretMovesItAndKeepsUndo() {
        let document = QuickPanelNoteDocument(
            kind: .fleetingNote, title: "", titleIsEditable: true, location: "inbox/Untitled.md", text: "# \nbody",
            initialCursor: 7, isNew: true
        ) { _ in .saved(location: nil) }
        let editor = QuickPanelNoteEditor(document: document)
        let undo = mount(editor)
        grouped(undo) { editor.textView.insertText("!", replacementRange: editor.textView.selectedRange()) }
        XCTAssertEqual(document.text, "# \nbody!")
        XCTAssertEqual(editor.textView.selectedRange(), range(8))
        grouped(undo) { document.text = "# Idea\nbody!" }
        XCTAssertEqual(editor.textView.string, "# Idea\nbody!")
        XCTAssertEqual(document.text, "# Idea\nbody!")
        XCTAssertEqual(editor.textView.selectedRange(), range(12), "the caret moves by the heading's length change")
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(editor.textView.string, "# \nbody!")
        undo.undo()
        XCTAssertEqual(editor.textView.string, "# \nbody", "typing before the rewrite still undoes")
        XCTAssertEqual(document.text, "# \nbody")
    }

    /// Each keystroke restyles only its lines, leaving exactly what restyling the whole note would; edits at a
    /// fence or the front matter restyle it all.
    func testRestylingTheEditedLinesMatchesAFullRestyle() throws {
        let editor = QuickPanelNoteEditor(document: note("---\na: 1\n---\n# Head\n> quote\n```\ncode\n```\ntext"))
        _ = mount(editor, groupsByEvent: true)
        let view = editor.textView
        let storage = try XCTUnwrap(view.textStorage)
        // Each anchor marks where in the text its edit goes: `‸` inserts, `«…»` is replaced.
        let edits = [
            ("> quote‸", "!"), ("code‸", " more"), ("text‸", "\n> new *q*"), ("a: 1‸", "2"), ("more\n«```\n»", ""),
            ("*q*‸", "\nz"), ("\nz‸", "\n"), ("z\n‸", "w"), ("H«ead»", ""),
        ]
        for (marked, insert) in edits {
            let (anchor, selection) = Marked.unmark(marked)
            let found = (view.string as NSString).range(of: anchor).location
            view.insertText(insert, replacementRange: range(found + selection.location, selection.length))
            let reference = NSTextStorage(string: view.string)
            XCTAssertEqual(view.decorations, QuickPanelNoteStyler.apply(to: reference), "after \(marked)")
            XCTAssertTrue(storage.isEqual(to: reference), "attributes after \(marked)")
        }
    }

    func testSlashMenuTracksTheQueryAndInsertsTheChoice() {
        let document = note("")
        let editor = QuickPanelNoteEditor(document: document)
        _ = mount(editor, groupsByEvent: true)
        func type(_ text: String) {
            for character in text {
                editor.textView.insertText(String(character), replacementRange: editor.textView.selectedRange())
            }
        }
        type("/")
        XCTAssertEqual(editor.slash?.anchor, 0)
        type("che")
        XCTAssertEqual(editor.slashMatches, [.checklist])
        XCTAssertTrue(editor.handleKey(keyCode: 36, characters: "\r", modifiers: []))
        XCTAssertEqual(document.text, "- [ ] ")
        XCTAssertNil(editor.slash)

        type(" a/")
        XCTAssertNil(editor.slash, "a slash inside a word is text")
        type("b /")
        XCTAssertNotNil(editor.slash)
        type("zzz")
        XCTAssertNil(editor.slash, "no match closes the menu and keeps what was typed")
        XCTAssertEqual(document.text, "- [ ]  a/b /zzz")
    }
}
