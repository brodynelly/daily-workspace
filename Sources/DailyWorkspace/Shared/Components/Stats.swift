import SwiftUI

/// A compact summary of counts: small term-over-value pairs in one row, wrapping to the next when the column is
/// narrow, with no tiles and no tray. A count is a projection of records, not evidence, so a stat is untoned
/// unless it reports a state (then it carries the tone's colour, mark and words). Numerals are tabular.
struct StatGrid<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        StatFlow { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

/// Stats left to right at their own width, `gap` apart, wrapping onto a new line when the next would not fit.
/// (macOS 14 has no subview iteration, so this is a small `Layout`.)
struct StatFlow: Layout {
    static let gap = Space.s8
    static let lineGap = Space.s3

    /// Where each stat goes for a column `width` wide (nil: one line), and the size the stats take.
    static func arrange(_ sizes: [CGSize], width: CGFloat?) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for size in sizes {
            if x > 0, let width, x + size.width > width {
                y += lineHeight + lineGap
                x = 0
                lineHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + gap
            lineHeight = max(lineHeight, size.height)
        }
        return (origins, CGSize(width: widest, height: sizes.isEmpty ? 0 : y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let layout = Self.arrange(sizes, width: proposal.width)
        return CGSize(width: proposal.width ?? layout.size.width, height: layout.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let layout = Self.arrange(sizes, width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let origin = layout.origins[index]
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), anchor: .topLeading,
                proposal: ProposedViewSize(sizes[index]))
        }
    }
}

/// One term and its value, with an optional comparison line ("+3 since yesterday"): the term small and muted,
/// the value under it. Static; the value is already formatted by the caller. Pass `tone` only when the stat
/// reports a state ("2 of 3 sources connected"): the value then takes the tone's colour and mark.
struct StatTile: View {
    let term: String
    let value: String
    var comparison: String?
    var tone: Tone?

    init(_ term: String, value: String, comparison: String? = nil, tone: Tone? = nil) {
        self.term = term
        self.value = value
        self.comparison = comparison
        self.tone = tone
    }

    init(_ term: String, value: Int, comparison: String? = nil, tone: Tone? = nil) {
        self.init(term, value: value.formatted(), comparison: comparison, tone: tone)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sHalf) {
            Text(term)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                if let tone { ToneMark(tone: tone) }
                Text(verbatim: value)
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(tone?.foreground ?? Theme.ink)
                    .monospacedDigit()
            }
            if let comparison {
                Text(comparison).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted).monospacedDigit()
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// One term and value for `Facts`.
struct Fact: Identifiable {
    let id = UUID()
    let term: String
    let value: String
    /// Paths, ids and hashes render whole in monospace.
    var monospaced = false

    init(_ term: String, _ value: String, monospaced: Bool = false) {
        self.term = term
        self.value = value
        self.monospaced = monospaced
    }
}

/// Term and value pairs, aligned like a macOS form's two columns: terms muted and right-aligned in a column up to
/// 140 pt, values in ink beside them, wrapped and never truncated. A narrow column puts each term over its value.
struct Facts<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1Half) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Facts where Content == ForEach<[Fact], UUID, FactRow<Text>> {
    init(_ items: [Fact]) {
        self.init {
            ForEach(items) { item in
                FactRow(item.term) {
                    Text(verbatim: item.value)
                        .font(item.monospaced ? TextRole.mono.font : TextRole.body.font)
                }
            }
        }
    }
}

/// One row of `Facts`: the term, then any value view (a `ShortId`, a badge, text).
struct FactRow<Value: View>: View {
    let term: String
    @ViewBuilder var value: Value

    init(_ term: String, @ViewBuilder value: () -> Value) {
        self.term = term
        self.value = value()
    }

    var body: some View {
        FactColumns {
            Text(term)
                .fontWeight(.medium)
                .foregroundStyle(Theme.inkMuted)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            // One view however many the builder gives, side by side as before.
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) { value }
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textRole(.body, lineBox: false)
        .accessibilityElement(children: .combine)
    }
}

/// The two columns of a `FactRow`: the term right-aligned in its column and the value beside it on the same first
/// baseline, or, when the row is too narrow for both, the term above the value.
struct FactColumns: Layout {
    static let gap = Space.s2
    /// Below this width the term goes above its value.
    static let stackBelow: CGFloat = 240

    /// The term column's width for a row `width` wide, or nil when the term goes above the value.
    static func termWidth(for width: CGFloat) -> CGFloat? {
        guard width >= stackBelow else { return nil }
        return min(Metrics.factsTerm, (width * 0.4).rounded(.down))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = proposal.width ?? Metrics.factsTerm * 4
        let (term, value) = (subviews[0], subviews[1])
        if let column = Self.termWidth(for: width) {
            let valueWidth = width - column - Self.gap
            let termSize = term.sizeThatFits(ProposedViewSize(width: column, height: nil))
            let valueSize = value.sizeThatFits(ProposedViewSize(width: valueWidth, height: nil))
            let offsets = baselineOffsets(term: term, value: value, column: column, valueWidth: valueWidth)
            let height = max(offsets.term + termSize.height, offsets.value + valueSize.height)
            return CGSize(width: width, height: height)
        }
        let termSize = term.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let valueSize = value.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: termSize.height + Space.sHalf + valueSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let (term, value) = (subviews[0], subviews[1])
        if let column = Self.termWidth(for: bounds.width) {
            let valueWidth = bounds.width - column - Self.gap
            let offsets = baselineOffsets(term: term, value: value, column: column, valueWidth: valueWidth)
            let termSize = term.sizeThatFits(ProposedViewSize(width: column, height: nil))
            term.place(
                at: CGPoint(x: bounds.minX + column - termSize.width, y: bounds.minY + offsets.term),
                anchor: .topLeading, proposal: ProposedViewSize(width: column, height: nil))
            value.place(
                at: CGPoint(x: bounds.minX + column + Self.gap, y: bounds.minY + offsets.value),
                anchor: .topLeading, proposal: ProposedViewSize(width: valueWidth, height: nil))
        } else {
            let termSize = term.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            term.place(
                at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
            value.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + termSize.height + Space.sHalf), anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    /// Top offsets that put the term and the value on the same first baseline.
    private func baselineOffsets(
        term: LayoutSubview, value: LayoutSubview, column: CGFloat, valueWidth: CGFloat
    ) -> (term: CGFloat, value: CGFloat) {
        let termBaseline = term.dimensions(in: ProposedViewSize(width: column, height: nil))[.firstTextBaseline]
        let valueBaseline = value.dimensions(in: ProposedViewSize(width: valueWidth, height: nil))[.firstTextBaseline]
        let shared = max(termBaseline, valueBaseline)
        return (shared - termBaseline, shared - valueBaseline)
    }
}
