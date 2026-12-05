import AppKit
import SwiftUI

/// The popup's editor: a plain-text `NSTextView` (TextKit 1) that keeps the note's characters exactly as loaded.
/// Markdown is drawn with attributes only; code-block fills and quote bars are painted behind the text. Return
/// continues lists, a click on `[ ]` toggles it as an ordinary undoable edit, and every helper edit goes through
/// `apply(_:)`, so ⌘Z undoes it like typing.
final class QuickPanelNoteTextView: NSTextView {
    var decorations = QuickPanelNoteStyler.Decorations() {
        didSet { if decorations != oldValue { needsDisplay = true } }
    }
    /// Called for Esc when no key monitor took it first (`cancelOperation` would otherwise open completions).
    var onEscape: (() -> Void)?

    /// A text view for `text` with every substitution off: no smart quotes or dashes, text replacement, spelling
    /// correction, link or data detection, inline predictions, smart insert or rich text. Its string is exactly
    /// `text`.
    static func make(text: String) -> QuickPanelNoteTextView {
        let view = QuickPanelNoteTextView(usingTextLayoutManager: false)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.isGrammarCheckingEnabled = false
        view.inlinePredictionType = .no
        view.usesFontPanel = false
        view.usesRuler = false
        view.allowsDocumentBackgroundColorChange = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.insertionPointColor = NSColor(PascalInk.title)
        view.selectedTextAttributes = [.backgroundColor: NSColor(PascalInk.cyan).withAlphaComponent(0.3)]
        view.textContainerInset = NSSize(width: PascalMetrics.edgeInset + 4, height: 6)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Note text")
        view.string = text
        view.typingAttributes = QuickPanelNoteStyler.baseAttributes
        return view
    }

    /// Applies a helper edit as one undo step and selects its result.
    func apply(_ change: QuickPanelNoteChange) {
        guard let storage = textStorage, NSMaxRange(change.range) <= storage.length else { return }
        breakUndoCoalescing()
        guard shouldChangeText(in: change.range, replacementString: change.replacement) else { return }
        storage.replaceCharacters(in: change.range, with: change.replacement)
        didChangeText()
        breakUndoCoalescing()
        setSelectedRange(change.selection)
        scrollRangeToVisible(change.selection)
    }

    /// Return continues a list or ends an empty item; otherwise it inserts the note's own line break, so a CRLF
    /// note stays CRLF.
    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText() else { return super.insertNewline(sender) }
        if let change = QuickPanelNoteList.continuation(in: string, selection: selectedRange()) {
            apply(change)
            return
        }
        let lineBreak = QuickPanelNoteLineBreak.of(string)
        if lineBreak == "\n" {
            super.insertNewline(sender)
        } else {
            insertText(lineBreak, replacementRange: selectedRange())
        }
    }

    /// ⌃Return and ⌥Return break the line with the note's own line break as well (never U+2028), without
    /// continuing a list.
    override func insertLineBreak(_ sender: Any?) {
        insertText(QuickPanelNoteLineBreak.of(string), replacementRange: selectedRange())
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        insertText(QuickPanelNoteLineBreak.of(string), replacementRange: selectedRange())
    }

    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() } else { super.cancelOperation(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, event.modifierFlags.isDisjoint(with: [.shift, .command, .option]),
            let index = checkboxIndex(at: convert(event.locationInWindow, from: nil)),
            let change = QuickPanelNoteList.toggleCheckbox(in: string, at: index, selection: selectedRange())
        {
            apply(change)
            return
        }
        super.mouseDown(with: event)
    }

    /// The character under `point` when it is drawn there (not merely the nearest one on the line).
    private func checkboxIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard rect.contains(inContainer) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawDecorations(in: dirtyRect)
        super.draw(dirtyRect)
    }

    /// Code blocks on a rounded fill across the column; quotes with a bar at their left edge.
    private func drawDecorations(in dirtyRect: NSRect) {
        guard let layoutManager, let textContainer,
            !decorations.codeBlocks.isEmpty || !decorations.quotes.isEmpty
        else { return }
        let origin = textContainerOrigin
        let left = origin.x + textContainer.lineFragmentPadding
        let width = max(0, textContainer.size.width - 2 * textContainer.lineFragmentPadding)
        func bounds(_ range: NSRange) -> NSRect? {
            guard NSMaxRange(range) <= (textStorage?.length ?? 0) else { return nil }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            return rect.offsetBy(dx: origin.x, dy: origin.y)
        }
        QuickPanelNoteStyler.blockFill.setFill()
        for range in decorations.codeBlocks {
            guard let rect = bounds(range) else { continue }
            let fill = NSRect(x: left, y: rect.minY - 4, width: width, height: rect.height + 8)
            guard fill.intersects(dirtyRect) else { continue }
            let radius = PascalMetrics.controlCornerRadius
            NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
        }
        QuickPanelNoteStyler.marker.setFill()
        for range in decorations.quotes {
            guard let rect = bounds(range) else { continue }
            let bar = NSRect(
                x: left + 2, y: rect.minY, width: 3, height: rect.height - QuickPanelNoteStyler.lineSpacing)
            guard bar.intersects(dirtyRect) else { continue }
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

/// Hosts the editor model's scroll view, which owns the text view, so SwiftUI updates never reload the text.
struct QuickPanelNoteTextBody: NSViewRepresentable {
    let editor: QuickPanelNoteEditor

    func makeNSView(context: Context) -> NSScrollView { editor.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}
