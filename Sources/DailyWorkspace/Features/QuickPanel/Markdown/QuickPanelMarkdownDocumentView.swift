import SwiftUI

/// A note or file rendered as Markdown, read-only: Obsidian's reading view (Raycast Notes' look) on the panel's type
/// roles. `QuickPanelMarkdownDocument` parses the text; `QuickPanelMarkdownBlockView` draws each block. Text can be
/// selected, nothing is loaded (images and embeds are named chips), and links open only on a click.
struct QuickPanelMarkdownDocumentView: View {
    /// The text exactly as read.
    let text: String
    /// The source line (0-based) the keyboard has scrolled to. The view keeps its anchor at the top: the line itself
    /// when it starts a block, a code line, a table row or a quoted block, or else the block that holds it.
    var scroll: Int = 0
    /// For places already inside a scroll view (the list detail pane): the view does not scroll itself, and
    /// `scroll` is ignored.
    var embedded = false

    @StateObject private var parsed = QuickPanelMarkdownDocumentCache()
    private typealias Ink = PascalInk

    var body: some View {
        let document = parsed.document(for: text)
        if embedded {
            blocks(document, proxy: nil)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    blocks(document, proxy: proxy)
                        .padding(.trailing, 6)
                        .padding(.bottom, 8)
                }
                .onChange(of: scroll, initial: true) { _, line in
                    reveal(line, in: parsed.document(for: text), proxy: proxy)
                }
                .onChange(of: text) { _, newText in
                    reveal(scroll, in: parsed.document(for: newText), proxy: proxy)
                }
            }
        }
    }

    /// Scrolls `line`'s anchor to the top. An anchor inside a block the lazy stack has not laid out has no view to
    /// scroll to yet, so the block's top goes first and the anchor follows once that block appears.
    private func reveal(_ line: Int, in document: QuickPanelMarkdownDocument, proxy: ScrollViewProxy) {
        guard let anchor = document.anchor(containing: line) else { return }
        if anchor.line == anchor.top || parsed.isShown(anchor.top) {
            parsed.pending = nil
            proxy.scrollTo(anchor.line, anchor: .top)
        } else {
            parsed.pending = anchor
            proxy.scrollTo(anchor.top, anchor: .top)
        }
    }

    @ViewBuilder
    private func blocks(_ document: QuickPanelMarkdownDocument, proxy: ScrollViewProxy?) -> some View {
        if document.isEmpty {
            Text("Empty")
                .panelText(.callout)
                .foregroundStyle(Ink.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            stack(document, proxy: proxy)
        }
    }

    /// The blocks in a lazy stack, each identified by its source line (top-level blocks start on distinct lines).
    private func stack(_ document: QuickPanelMarkdownDocument, proxy: ScrollViewProxy?) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(document.blocks.enumerated()), id: \.element.line) { index, block in
                QuickPanelMarkdownBlockView(block: block)
                    .padding(.top, QuickPanelMarkdownBlockView.gap(before: index, in: document.blocks, spacing: 10))
                    .id(block.line)
                    .onAppear {
                        guard let line = parsed.appeared(block.line), let proxy else { return }
                        Task { @MainActor in proxy.scrollTo(line, anchor: .top) }
                    }
                    .onDisappear { parsed.disappeared(block.line) }
            }
            if document.truncatedLines > 0 {
                Text(
                    "Truncated: showing the first \(QuickPanelMarkdownDocument.lineCap.formatted()) of "
                        + "\(document.lineCount.formatted()) lines."
                )
                .panelText(.caption)
                .foregroundStyle(Ink.tertiary)
                .padding(.top, 10)
            }
        }
        .foregroundStyle(Ink.primary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The parsed document for the view's current text, so a scroll or a redraw does not parse the note again, and
/// which top-level blocks the lazy stack has laid out. Nothing here is published: it never redraws the view.
@MainActor
final class QuickPanelMarkdownDocumentCache: ObservableObject {
    private var text: String?
    private var document = QuickPanelMarkdownDocument.empty
    /// Lines of the top-level blocks laid out now.
    private var shown: Set<Int> = []
    /// An anchor inside a block that was not laid out when the keyboard scrolled to it.
    var pending: QuickPanelMarkdownDocument.Anchor?

    func document(for text: String) -> QuickPanelMarkdownDocument {
        if text != self.text {
            self.text = text
            document = QuickPanelMarkdownDocument.parse(text)
            pending = nil
        }
        return document
    }

    func isShown(_ top: Int) -> Bool {
        shown.contains(top)
    }

    /// Records that the block on line `top` appeared, and returns the pending anchor's line when it is in it.
    func appeared(_ top: Int) -> Int? {
        shown.insert(top)
        guard let pending, pending.top == top else { return nil }
        self.pending = nil
        return pending.line
    }

    func disappeared(_ top: Int) {
        shown.remove(top)
    }
}
