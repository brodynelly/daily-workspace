import SwiftUI

/// One Markdown block in the panel's type roles: H1 `.search`, H2 `.title`, H3 `.headline`, H4–H6 `.body`, all
/// semibold; `.body` prose with its line breaks; lists on one hanging indent; boxes drawn as written (done ones
/// recede); `.code` on a `pane` fill; quotes and callouts as tinted boxes; tables as a grid; embeds as chips.
/// Inside tall blocks each code line, table row and quoted block carries the id of its source line, the same lines
/// `QuickPanelMarkdownDocument.anchors` lists, so a keyboard scroll can land inside the block.
struct QuickPanelMarkdownBlockView: View {
    typealias Document = QuickPanelMarkdownDocument
    let block: Document.Block
    private typealias Ink = PascalInk

    /// The list marker column: wide enough for `10.`, so item text lines up whatever the marker.
    static let markerWidth: CGFloat = 20
    static let indentStep: CGFloat = 18
    private static let bullets = ["•", "◦", "▪"]

    var body: some View {
        switch block.kind {
        case .code, .quote, .callout, .table: boxed
        default: flow
        }
    }

    @ViewBuilder private var flow: some View {
        switch block.kind {
        case .properties(let properties): propertyList(properties)
        case .heading(let level, let text): heading(level: level, text: text)
        case .paragraph(let text):
            Self.inline(text)
                .panelText(.body)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .item(let marker, let text, let depth): item(marker: marker, text: text, depth: depth)
        case .embed(let name): QuickPanelMarkdownEmbedChip(name: name)
        case .rule: QuickPanelHairline().padding(.vertical, 6)
        default: EmptyView()
        }
    }

    @ViewBuilder private var boxed: some View {
        switch block.kind {
        case .code(let language, let text): code(language: language, text: text)
        case .quote(let blocks): quote(blocks)
        case .callout(let callout): QuickPanelMarkdownCalloutView(callout: callout, line: block.line)
        case .table(let table): QuickPanelMarkdownTableView(table: table, line: block.line)
        default: EmptyView()
        }
    }

    /// A block's inline Markdown, parsed with the document, as one `Text` over one flat attributed string.
    static func inline(_ text: QuickPanelMarkdownText) -> Text {
        Text(QuickPanelMarkdownInline.attributed(text.runs))
    }

    private func heading(level: Int, text: QuickPanelMarkdownText) -> some View {
        let role: PanelText = level == 1 ? .search : level == 2 ? .title : level == 3 ? .headline : .body
        return Self.inline(text)
            .panelText(role, weight: .semibold)
            .foregroundStyle(level <= 2 ? Ink.title : Ink.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, level == 1 ? 8 : level == 2 ? 6 : 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func item(marker: Document.ListMarker, text: QuickPanelMarkdownText, depth: Int) -> some View {
        let done = marker == .task(done: true)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            markerText(marker, depth: depth)
                .frame(minWidth: Self.markerWidth, alignment: .trailing)
            Self.inline(text)
                .foregroundStyle(done ? Ink.tertiary : Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panelText(.body)
        .lineSpacing(3)
        .padding(.leading, CGFloat(depth) * Self.indentStep)
    }

    /// The bullet, number or box, drawn as written. A box is display only: nothing here reads it as a task.
    @ViewBuilder
    private func markerText(_ marker: Document.ListMarker, depth: Int) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: Self.bullets[depth % Self.bullets.count])
                .foregroundStyle(Ink.secondary)
                .accessibilityHidden(true)
        case .number(let number):
            Text(verbatim: number)
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
        case .task(let done):
            Text(Image(systemName: done ? "checkmark.square.fill" : "square"))
                .foregroundStyle(done ? Ink.tertiary : Ink.secondary)
                .accessibilityLabel(done ? "Checked box" : "Empty box")
        }
    }

    private func propertyList(_ properties: [Document.Property]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(properties.enumerated()), id: \.offset) { _, property in
                GridRow {
                    // As wide as the longest key, up to 140 pt; the value takes the rest.
                    Text(verbatim: property.key)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(verbatim: property.value.isEmpty ? "—" : property.value)
                        .foregroundStyle(property.value.isEmpty ? Ink.tertiary : Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .panelText(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.box.fill(Ink.pane))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Properties")
    }

    /// Fenced code in SF Mono on a `pane` fill, wrapped, never clipped, with its language above it. Each line is
    /// its own row with its source line's id (the first follows the fence), laid out lazily, so a long block, or
    /// an unclosed fence that runs to the end, scrolls line by line.
    private func code(language: String, text: String) -> some View {
        let lines = Document.sourceLines(text)
        let first = block.line + 1
        return VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty {
                Text(verbatim: language)
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
            }
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(first..<(first + lines.count), id: \.self) { line in
                    let source = lines[line - first]
                    Text(verbatim: source.isEmpty ? " " : source)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(line)
                }
            }
            .panelText(.code)
            .foregroundStyle(Ink.primary)
            .lineSpacing(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.box.fill(Ink.pane))
        .overlay(Self.box.strokeBorder(Ink.subtleRule, lineWidth: 0.5))
    }

    private func quote(_ blocks: [Document.Block]) -> some View {
        QuickPanelMarkdownBlockStack(blocks: blocks, skipping: block.line)
            .foregroundStyle(Ink.secondary)
            .padding(.leading, 14)
            .padding([.vertical, .trailing], 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                Rectangle().fill(Ink.activeRule).frame(width: 2)
            }
            .background(Ink.pane)
            .clipShape(Self.box)
    }

    static var box: RoundedRectangle {
        RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
    }

    /// Space above `blocks[index]`: none for the first, a tight 4 pt between list items (a list reads as one
    /// unit), and `spacing` otherwise.
    static func gap(before index: Int, in blocks: [Document.Block], spacing: CGFloat) -> CGFloat {
        guard index > 0 else { return 0 }
        if case .item = blocks[index].kind, case .item = blocks[index - 1].kind { return 4 }
        return spacing
    }
}

/// Blocks inside a quote or a callout, each with its source line's id.
struct QuickPanelMarkdownBlockStack: View {
    let blocks: [QuickPanelMarkdownDocument.Block]
    /// The enclosing quote's line. A quote's first block starts on it and takes no id, so the id stays the quote's.
    let skipping: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                let view = QuickPanelMarkdownBlockView(block: block)
                    .padding(.top, QuickPanelMarkdownBlockView.gap(before: index, in: blocks, spacing: 8))
                if block.line == skipping {
                    view
                } else {
                    view.id(block.line)
                }
            }
        }
    }
}

/// An image or embed on its own line: its kind's symbol and name. The file or URL is never loaded.
struct QuickPanelMarkdownEmbedChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: QuickPanelMarkdownInline.embedSymbol(for: name))
                .panelIcon(.small)
            Text(verbatim: name)
                .panelText(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(PascalInk.secondary)
        .padding(.horizontal, 8)
        .frame(height: PascalMetrics.controlSize)
        .background(QuickPanelMarkdownBlockView.box.fill(PascalInk.header))
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Embedded \(name), not loaded")
    }
}
