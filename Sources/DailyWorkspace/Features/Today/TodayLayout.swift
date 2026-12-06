import SwiftUI

/// A quiet block of Today's source-backed content, with a small colour marker beside its heading.
struct TodaySection<Accessory: View, Content: View>: View {
    let title: String
    /// The heading marker's colour distinguishes sections without filling the reading column.
    var wash: Color
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        _ title: String, wash: Color = Theme.surfaceRaised, @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.wash = wash
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .center, spacing: Space.s2) {
                RoundedRectangle(cornerRadius: Radius.xs)
                    .fill(wash)
                    .frame(width: 3, height: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                accessory
            }
            .frame(minHeight: Metrics.controlMd)
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .washCard(Theme.surfaceRaised)
        .accessibilityElement(children: .contain)
    }
}

extension TodaySection where Accessory == EmptyView {
    init(_ title: String, wash: Color = Theme.surfaceRaised, @ViewBuilder content: () -> Content) {
        self.init(title, wash: wash, accessory: { EmptyView() }, content: content)
    }
}

/// Rows with a hairline between them (none above the first or below the last).
struct TodayRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    @ViewBuilder let row: (Data.Element) -> Row

    init(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.row = row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
                if index > 0 { Divider() }
                row(element)
            }
        }
    }
}

/// A section's way to its full screen ("Open Loops ›"): a small borderless button in the secondary ink, so it
/// never competes with the view's one accent action.
struct TodayLink: View {
    let title: String
    let accessibilityLabel: String
    let action: () -> Void

    init(_ title: String, accessibilityLabel: String, action: @escaping () -> Void) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sHalf) {
                Text(title)
                Image(systemName: "chevron.forward")
                    .font(.system(size: TextRole.caption.size, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.inkMuted)
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .accessibilityLabel(accessibilityLabel)
        .help(accessibilityLabel)
    }
}

/// Two columns side by side (equal halves, as tall as the taller one) when there is room, stacked otherwise.
/// Exactly two subviews; each keeps its identity across the switch, so a capture draft survives a window resize.
struct TodayColumns: Layout {
    static let gap = Space.s6
    /// Room for an agenda row (time, title, calendar) and a due row (title, status, action) in each half.
    static let minimumSideBySide: CGFloat = 720

    static func widths(_ total: CGFloat) -> (CGFloat, CGFloat)? {
        guard total >= minimumSideBySide else { return nil }
        let leading = ((total - gap) / 2).rounded(.down)
        return (leading, total - gap - leading)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.minimumSideBySide
        if let (left, right) = Self.widths(width) {
            let heights = zip(subviews, [left, right]).map {
                $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height
            }
            return CGSize(width: width, height: heights.max() ?? 0)
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + Self.gap * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let (left, right) = Self.widths(bounds.width) {
            let height = zip(subviews, [left, right]).map {
                $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height
            }.max()
            var x = bounds.minX
            for (subview, width) in zip(subviews, [left, right]) {
                subview.place(
                    at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: height))
                x += width + Self.gap
            }
            return
        }
        var y = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(
                at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil))
            y += size.height + Self.gap
        }
    }
}
