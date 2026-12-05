import AppKit
import Combine
import SwiftUI

/// One open document in the note popup: its text view, the `/` menu, the ⌘K actions panel and the inline
/// "save before closing?" ask. The text view's string is always exactly `document.text`; the editor writes nothing
/// anywhere and saves only through `document.save()`.
@MainActor
final class QuickPanelNoteEditor: NSObject, ObservableObject, NSTextViewDelegate {
    /// What the ask decides: closing the popup, or replacing this document with another one.
    enum Pending {
        case close
        case replace(QuickPanelNoteDocument)
    }

    enum Choice {
        case save, discard, keepEditing
    }

    /// The open `/` menu: where its `/` is, what follows it, the highlighted command and the `/`'s rect in the
    /// popup's (top-left) coordinates.
    struct Slash: Equatable {
        var anchor: Int
        var query = ""
        var selected = 0
        var caret = CGRect.zero
    }

    let document: QuickPanelNoteDocument
    let textView: QuickPanelNoteTextView
    let scrollView = NSScrollView()
    /// This document's own undo history, so ⌘Z never reaches another document's text in the reused window.
    let undoHistory = UndoManager()
    @Published private(set) var counts: QuickPanelNoteCounts
    @Published var slash: Slash?
    @Published private(set) var pending: Pending?
    /// True while the ask's Save runs.
    @Published private(set) var isResolving = false
    @Published var actionsVisible = false
    @Published var actionsQuery = "" { didSet { actionsSelection = 0 } }
    @Published var actionsSelection = 0
    /// A short confirmation in the toolbar ("Copied note").
    @Published var flash: String?

    /// The popup's SwiftUI root, for placing the slash menu at the caret.
    weak var host: NSView?
    var onClose: () -> Void = {}
    var onReplace: (QuickPanelNoteDocument) -> Void = { _ in }
    var now: () -> Date = { Date() }
    var pasteboard = NSPasteboard.general

    private var slashCandidate: Int?
    /// The newest close or replace asked for while the ask's Save runs; the save finishes it instead.
    private var queued: Pending?
    /// Set while the owner's text is applied, so it is not echoed back into `document.text`.
    private var isApplyingDocumentText = false
    /// The text storage's character edits since the last restyle, and the last one (its range in the new text and
    /// change in length): a single edit restyles only its lines.
    private var editCount = 0
    private var lastEdit = (range: NSRange(), delta: 0)
    private var countsTask: Task<Void, Never>?
    var flashTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    init(document: QuickPanelNoteDocument) {
        self.document = document
        textView = .make(text: document.text)
        counts = QuickPanelNoteCounts(document.text)
        super.init()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.findBarPosition = .aboveContent
        scrollView.documentView = textView
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.onEscape = { [weak self] in self?.handleEscape() }
        textView.setSelectedRange(Self.cursor(document.initialCursor, in: document.text))
        restyle()
        document.$text.dropFirst().sink { [weak self] text in
            MainActor.assumeIsolated { self?.documentTextChanged(text) }
        }.store(in: &subscriptions)
    }

    /// `offset` clamped into the text and moved off the middle of a composed character (a surrogate pair, `\r\n`).
    static func cursor(_ offset: Int, in text: String) -> NSRange {
        let source = text as NSString
        var location = min(max(offset, 0), source.length)
        if location > 0, location < source.length {
            location = min(location, source.rangeOfComposedCharacterSequence(at: location).location)
        }
        return NSRange(location: location, length: 0)
    }

    /// Closing would lose typed text: the document has edits that are not stored.
    var needsAsk: Bool { document.isDirty }

    func focusBody(revealCaret: Bool = false) {
        textView.window?.makeFirstResponder(textView)
        if revealCaret, let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
            textView.scrollRangeToVisible(textView.selectedRange())
        }
    }

    /// Restyles the lines of the one edit since the last restyle, or the whole note after several (an IME
    /// composition, which is never restyled while it is marked) or none.
    func restyle() {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
        let (count, edit) = (editCount, lastEdit)
        editCount = 0
        textView.decorations =
            count == 1
            ? QuickPanelNoteStyler.apply(
                to: storage, edited: edit.range, delta: edit.delta, previous: textView.decorations)
            : QuickPanelNoteStyler.apply(to: storage)
        textView.typingAttributes = QuickPanelNoteStyler.baseAttributes
    }

    /// Two texts with the same UTF-16 code units: a literal comparison, so canonically equivalent but different
    /// text differs. Native and quick for the text view's own string.
    static func sameText(_ lhs: String, _ rhs: String) -> Bool { (lhs as NSString).isEqual(to: rhs) }

    /// The owner changed `document.text` (a reload, or a new note's `# title` line following its title): only the
    /// span that differs is replaced, as an ordinary undoable text-view edit, so the caret keeps its place in the
    /// text around it and the undo history survives.
    private func documentTextChanged(_ text: String) {
        guard let storage = textView.textStorage, !Self.sameText(storage.string, text) else { return }
        let change = QuickPanelNoteDiff.change(from: textView.string, to: text, selection: textView.selectedRange())
        isApplyingDocumentText = true
        defer { isApplyingDocumentText = false }
        slash = nil
        textView.breakUndoCoalescing()
        if textView.shouldChangeText(in: change.range, replacementString: change.replacement) {
            storage.replaceCharacters(in: change.range, with: change.replacement)
            textView.didChangeText()
            textView.breakUndoCoalescing()
            textView.setSelectedRange(change.selection)
        }
        if !Self.sameText(storage.string, text) {
            // The view refused the edit: show the owner's text as given.
            textView.string = text
            undoHistory.removeAllActions()
            textView.setSelectedRange(Self.cursor(change.selection.location, in: text))
            scheduleCounts(text)
            restyle()
        }
    }

    // MARK: NSTextViewDelegate

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        let opens =
            text == "/" && !isApplyingDocumentText && !view.hasMarkedText()
            && QuickPanelNoteSlash.opens(in: view.string, at: range.location)
        slashCandidate = opens ? range.location : nil
        return true
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undoHistory }

    func textDidChange(_ notification: Notification) {
        let text = textView.string
        if !isApplyingDocumentText, !Self.sameText(text, document.text) { document.text = text }
        scheduleCounts(text)
        restyle()
        if let candidate = slashCandidate {
            slashCandidate = nil
            slash = Slash(anchor: candidate)
        }
        refreshSlash()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if slash != nil { refreshSlash() }
    }

    /// Counting words takes a while in a long note, so it runs off the main thread once typing pauses.
    private func scheduleCounts(_ text: String) {
        countsTask?.cancel()
        countsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let counts = await Task.detached(priority: .utility) { QuickPanelNoteCounts(text) }.value
            guard !Task.isCancelled else { return }
            self?.counts = counts
        }
    }

    // MARK: Closing

    func requestClose() { request(.close) }

    /// Another document asked for the popup: ask first when this one would lose typed text.
    func requestReplace(with next: QuickPanelNoteDocument) { request(.replace(next)) }

    /// For quitting the app: shows the ask, as closing would, and returns true when typed text would be lost.
    func askBeforeQuitting() -> Bool {
        guard needsAsk else { return false }
        closeOverlays()
        if isResolving { queued = .close } else { pending = .close }
        return true
    }

    /// While the ask's Save runs, the newest request waits for it rather than replacing what the save finishes.
    private func request(_ request: Pending) {
        closeOverlays()
        if isResolving {
            queued = request
        } else if needsAsk {
            pending = request
        } else {
            finish(request)
        }
    }

    func resolve(_ choice: Choice) {
        guard let pending, !isResolving else { return }
        switch choice {
        case .keepEditing:
            self.pending = nil
            focusBody()
        case .discard:
            self.pending = nil
            document.title = document.savedTitle
            document.text = document.savedText
            finish(pending)
        case .save:
            isResolving = true
            Task { [weak self] in
                guard let self else { return }
                let saved = await self.commitSave()
                let latest = self.queued
                self.isResolving = false
                self.queued = nil
                self.pending = nil
                if saved {
                    self.finish(latest ?? pending)
                } else if let latest {
                    self.pending = latest  // Never answered: ask about it with the failure showing.
                } else {
                    self.focusBody()
                }
            }
        }
    }

    /// Saves what is in the editor now (after any save already running) and reports whether it is all stored.
    func commitSave() async -> Bool {
        while document.phase == .saving { try? await Task.sleep(for: .milliseconds(50)) }
        if document.canSave { await document.save() }
        guard case .saved = document.phase else { return false }
        return !document.isDirty
    }

    private func finish(_ pending: Pending) {
        switch pending {
        case .close: onClose()
        case .replace(let next): onReplace(next)
        }
    }

    private func closeOverlays() {
        slash = nil
        actionsVisible = false
    }

    func handleEscape() {
        if pending != nil {
            resolve(.keepEditing)
        } else if actionsVisible {
            actionsVisible = false
            focusBody()
        } else if slash != nil {
            slash = nil
        } else if scrollView.isFindBarVisible {
            find(.hideFindInterface)
        } else {
            requestClose()
        }
    }
}

extension QuickPanelNoteEditor: NSTextStorageDelegate {
    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            editCount += 1
            lastEdit = (editedRange, delta)
        }
    }
}

/// The `/` menu.
extension QuickPanelNoteEditor {
    var slashMatches: [QuickPanelNoteSlashCommand] {
        slash.map { QuickPanelNoteSlashCommand.matching($0.query) } ?? []
    }

    /// Follows the caret: the query is the text between the `/` and the caret. The menu closes when the caret
    /// leaves it, a space is typed or nothing matches; what was typed stays.
    func refreshSlash() {
        guard var state = slash else { return }
        let source = textView.string as NSString
        let selection = textView.selectedRange()
        guard selection.length == 0, state.anchor < source.length, source.character(at: state.anchor) == 0x2F,
            selection.location > state.anchor
        else {
            slash = nil
            return
        }
        let query = source.substring(
            with: NSRange(location: state.anchor + 1, length: selection.location - state.anchor - 1))
        let matches = QuickPanelNoteSlashCommand.matching(query)
        guard !query.contains(where: \.isWhitespace), !matches.isEmpty else {
            slash = nil
            return
        }
        if state.query != query {
            state.query = query
            state.selected = 0
        }
        state.selected = min(state.selected, matches.count - 1)
        state.caret = rectInHost(characterAt: state.anchor)
        if state != slash { slash = state }
    }

    func moveSlashSelection(by offset: Int) {
        let count = slashMatches.count
        guard var state = slash, count > 0 else { return }
        state.selected = (state.selected + offset + count) % count
        slash = state
    }

    /// Replaces the `/query` with `command`'s snippet (one undo step).
    func choose(_ command: QuickPanelNoteSlashCommand) {
        guard let state = slash else { return }
        let caret = max(textView.selectedRange().location, state.anchor + 1)
        slash = nil
        textView.apply(
            QuickPanelNoteSlash.apply(command, in: textView.string, slash: state.anchor, caret: caret, now: now()))
        focusBody()
    }

    private func rectInHost(characterAt location: Int) -> CGRect {
        guard let window = textView.window, let host else { return .zero }
        let screen = textView.firstRect(forCharacterRange: NSRange(location: location, length: 1), actualRange: nil)
        var rect = host.convert(window.convertFromScreen(screen), from: nil)
        if !host.isFlipped { rect.origin.y = host.bounds.height - rect.maxY }
        return rect
    }
}
