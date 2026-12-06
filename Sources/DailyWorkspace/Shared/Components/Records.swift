import SwiftUI

/// How a `RecordList` draws its records.
enum RecordListVariant: Sendable {
    /// Native list rows: hairline separators inset to the text, a 6 pt vertical inset and a hover highlight.
    case rows
    /// Separate records 4 pt apart, without separators or boxes. Static: no hover unless the record is
    /// actionable.
    case cards
}

private struct RecordListVariantKey: EnvironmentKey {
    static let defaultValue = RecordListVariant.cards
}

extension EnvironmentValues {
    var recordListVariant: RecordListVariant {
        get { self[RecordListVariantKey.self] }
        set { self[RecordListVariantKey.self] = newValue }
    }
}

/// A list of records (open loops, projects, events). Status lives in each record's own badge, never in an
/// edge colour.
struct RecordList<Content: View>: View {
    var variant: RecordListVariant = .cards
    @ViewBuilder var content: Content

    @Environment(\.recordRowOutdent) private var outdent

    init(variant: RecordListVariant = .cards, @ViewBuilder content: () -> Content) {
        self.variant = variant
        self.content = content()
    }

    var body: some View {
        switch variant {
        case .rows:
            // Each row draws a top hairline; the first one is trimmed away, so lines fall only between rows. The
            // trim reaches past the sides so a row's highlight can span a grouped section.
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.top, -Metrics.borderWidth)
                .clipShape(TopEdgeTrim(outset: outdent))
                .environment(\.recordListVariant, .rows)
        case .cards:
            VStack(alignment: .leading, spacing: Space.s1) { content }
                .environment(\.recordListVariant, .cards)
        }
    }
}

/// The view's own rectangle, widened by `outset` on both sides: clips only the top and bottom edges.
private struct TopEdgeTrim: Shape {
    var outset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: -outset, dy: 0))
    }
}

/// One record. Free-form content, or the standard layout through
/// `RecordRow(title:meta:action:leading:trailing:)`. With an action the whole record is a button.
///
/// A native list row: the text 8 pt in from the row's edges, 6 pt above and below (at least `Metrics.rowHeight`
/// tall), secondary text muted, and a rounded hover highlight in the quiet fill of its ground. In a grouped
/// section (a `.card` panel, a `Tray`) the row reaches toward the section's edges so its text lines up with the
/// section's other content.
struct RecordRow<Content: View>: View {
    var action: (() -> Void)?
    @ViewBuilder var content: Content

    @Environment(\.recordListVariant) private var variant
    @Environment(\.componentGround) private var ground
    @Environment(\.recordRowOutdent) private var outdent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    /// The text's inset from the row's edges.
    static var inset: CGFloat { Space.s2Half }
    static var highlightRadius: CGFloat { Radius.md }

    init(action: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.action = action
        self.content = content()
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) { chrome }.buttonStyle(.plain)
            } else {
                chrome
            }
        }
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .padding(.horizontal, -min(outdent, Self.inset))
    }

    private var chrome: some View {
        let rows = variant == .rows
        let tint = hovered && (rows || action != nil)
        return VStack(alignment: .leading, spacing: Space.s1) { content }
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkBody)
            .monospacedDigit()
            .padding(.horizontal, Self.inset)
            .padding(.vertical, Space.s1Half)
            .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Self.highlightRadius, style: .continuous)
                    .fill(tint ? ground.quietFill : .clear)
                    .padding(.top, rows ? Metrics.borderWidth : 0)
            }
            .overlay(alignment: .top) {
                if rows { Hairline().padding(.horizontal, Self.inset) }
            }
            .contentShape(Rectangle())
    }
}

/// The standard record layout: an optional leading badge, a title with a muted meta line under it, and
/// trailing badges or actions. The trailing items keep their natural size beside the text while the text has
/// room; in a narrow row they go under the text and wrap, so a badge or a button is never squeezed or cut.
struct RecordRowLayout<Leading: View, Trailing: View>: View {
    let title: String
    var meta: String?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        RecordRowColumns {
            // Each part is one view (an empty one when the builder gives nothing), so the layout always has three.
            HStack(spacing: 0) { leading }
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let meta {
                    Text(meta)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            RecordTrailingFlow { trailing }
                .controlSize(.small)
        }
    }
}

/// `RecordRowLayout`'s three parts: leading, text and trailing, centred on one line while the text keeps
/// `minTextWidth` (or its whole width, if shorter); otherwise the trailing items go under the text.
struct RecordRowColumns: Layout {
    static let gap = Space.s3
    static let stackedGap = Space.s1Half
    static let minTextWidth: CGFloat = 180

    /// Whether the trailing items go under the text, for a row `width` wide.
    static func stacks(width: CGFloat, leading: CGFloat, textIdeal: CGFloat, trailing: CGFloat) -> Bool {
        guard trailing > 0 else { return false }
        let room = width - leading - (leading > 0 ? gap : 0) - trailing - gap
        return room < min(minTextWidth, textIdeal)
    }

    private struct Parts {
        let leading: CGSize
        let leadingGap: CGFloat
        let trailing: CGSize
        let textIdeal: CGFloat
    }

    private func parts(_ subviews: Subviews) -> Parts {
        let leading = subviews[0].sizeThatFits(.unspecified)
        return Parts(
            leading: leading, leadingGap: leading.width > 0 ? Self.gap : 0,
            trailing: subviews[2].sizeThatFits(.unspecified),
            textIdeal: subviews[1].sizeThatFits(.unspecified).width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let parts = parts(subviews)
        let trailingGap = parts.trailing.width > 0 ? Self.gap : 0
        guard let width = proposal.width, width.isFinite else {
            let height = max(parts.leading.height, subviews[1].sizeThatFits(.unspecified).height, parts.trailing.height)
            let width = parts.leading.width + parts.leadingGap + parts.textIdeal + trailingGap + parts.trailing.width
            return CGSize(width: width, height: height)
        }
        let content = width - parts.leading.width - parts.leadingGap
        if Self.stacks(
            width: width, leading: parts.leading.width, textIdeal: parts.textIdeal, trailing: parts.trailing.width)
        {
            let text = subviews[1].sizeThatFits(ProposedViewSize(width: content, height: nil))
            let trailing = subviews[2].sizeThatFits(ProposedViewSize(width: content, height: nil))
            return CGSize(
                width: width, height: max(parts.leading.height, text.height + Self.stackedGap + trailing.height))
        }
        let textWidth = content - trailingGap - parts.trailing.width
        let text = subviews[1].sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        return CGSize(width: width, height: max(parts.leading.height, text.height, parts.trailing.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let parts = parts(subviews)
        let trailingGap = parts.trailing.width > 0 ? Self.gap : 0
        let content = bounds.width - parts.leading.width - parts.leadingGap
        let textX = bounds.minX + parts.leading.width + parts.leadingGap
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(parts.leading))
        if Self.stacks(
            width: bounds.width, leading: parts.leading.width, textIdeal: parts.textIdeal,
            trailing: parts.trailing.width)
        {
            let textProposal = ProposedViewSize(width: content, height: nil)
            let text = subviews[1].sizeThatFits(textProposal)
            let trailingProposal = ProposedViewSize(width: content, height: nil)
            let trailing = subviews[2].sizeThatFits(trailingProposal)
            let top = bounds.midY - (text.height + Self.stackedGap + trailing.height) / 2
            subviews[1].place(at: CGPoint(x: textX, y: top), anchor: .topLeading, proposal: textProposal)
            subviews[2].place(
                at: CGPoint(x: textX, y: top + text.height + Self.stackedGap), anchor: .topLeading,
                proposal: trailingProposal)
            return
        }
        let textProposal = ProposedViewSize(width: content - trailingGap - parts.trailing.width, height: nil)
        subviews[1].place(at: CGPoint(x: textX, y: bounds.midY), anchor: .leading, proposal: textProposal)
        subviews[2].place(
            at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(parts.trailing))
    }
}

/// A record's trailing badges and actions, 8 pt apart at their natural size: one line when there is room,
/// wrapping onto more lines (leading-aligned, each line centred) when there is not.
struct RecordTrailingFlow: Layout {
    static let spacing = Space.s2

    /// The index ranges of each line for items `widths` wide in a column `width` wide (nil: one line).
    static func lines(_ widths: [CGFloat], width: CGFloat?) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var x: CGFloat = 0
        for (index, itemWidth) in widths.enumerated() {
            // Half a point of slack, so a line measured at its own ideal width never wraps on rounding.
            if index > start, let width, x + spacing + itemWidth > width + 0.5 {
                lines.append(start..<index)
                start = index
                x = itemWidth
            } else {
                x += (index > start ? spacing : 0) + itemWidth
            }
        }
        if start < widths.count { lines.append(start..<widths.count) }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let lines = Self.lines(sizes.map(\.width), width: proposal.width)
        var width: CGFloat = 0
        var height: CGFloat = 0
        for (number, line) in lines.enumerated() {
            let lineWidth = sizes[line].map(\.width).reduce(0, +) + Self.spacing * CGFloat(line.count - 1)
            width = max(width, lineWidth)
            height += (sizes[line].map(\.height).max() ?? 0) + (number > 0 ? Self.spacing : 0)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for line in Self.lines(sizes.map(\.width), width: bounds.width) {
            let lineHeight = sizes[line].map(\.height).max() ?? 0
            var x = bounds.minX
            for index in line {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + lineHeight / 2), anchor: .leading, proposal: ProposedViewSize(sizes[index])
                )
                x += sizes[index].width + Self.spacing
            }
            y += lineHeight + Self.spacing
        }
    }
}

extension RecordRow {
    init<Leading: View, Trailing: View>(
        title: String, meta: String? = nil, action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
    ) where Content == RecordRowLayout<Leading, Trailing> {
        self.init(action: action) {
            RecordRowLayout(title: title, meta: meta, leading: leading, trailing: trailing)
        }
    }

    init<Trailing: View>(
        title: String, meta: String? = nil, action: (() -> Void)? = nil, @ViewBuilder trailing: () -> Trailing
    ) where Content == RecordRowLayout<EmptyView, Trailing> {
        self.init(title: title, meta: meta, action: action, leading: { EmptyView() }, trailing: trailing)
    }

    init(title: String, meta: String? = nil, action: (() -> Void)? = nil)
    where Content == RecordRowLayout<EmptyView, EmptyView> {
        self.init(title: title, meta: meta, action: action, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}
