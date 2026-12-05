import SwiftUI

/// A section heading row: the section title (`TextRole.sectionTitle`, the display face), then descriptor chips,
/// badges or actions on the trailing side, with an optional one-line description under it.
struct SectionHeading<Accessory: View>: View {
    let title: String
    var description: String?
    @ViewBuilder var accessory: Accessory

    init(_ title: String, description: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.description = description
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sHalf) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(title)
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.s2) { accessory }
                    .controlSize(.small)
            }
            if let description {
                Text(description)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: Metrics.measure, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension SectionHeading where Accessory == EmptyView {
    init(_ title: String, description: String? = nil) {
        self.init(title, description: description) { EmptyView() }
    }
}

/// A titled section of a screen.
/// - `card`: a Playground card (raised fill, 2 pt ink outline, hard offset shadow, 16 pt radius and inset) with
///   the heading inside it, above the content. No hover, no dimming. With a `wash`, the card is a Playroom card on
///   that wash instead of the raised fill.
/// - `subpanel`: ruled off with a top hairline (inside a card or a detail column), 12 pt gap.
/// - `plain`: no chrome, 8 pt gap.
struct Panel<Accessory: View, Content: View>: View {
    enum Variant { case card, subpanel, plain }

    let title: String
    var description: String?
    var variant: Variant = .card
    var wash: Wash?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        _ title: String, description: String? = nil, variant: Variant = .card, wash: Wash? = nil,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.description = description
        self.variant = variant
        self.wash = wash
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        switch variant {
        case .card:
            VStack(alignment: .leading, spacing: Space.s3) {
                heading
                content
            }
            .cardGround(wash)
            .accessibilityElement(children: .contain)
        case .subpanel:
            VStack(alignment: .leading, spacing: Space.s3) {
                heading
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.s4)
            .overlay(alignment: .top) { Hairline() }
            .accessibilityElement(children: .contain)
        case .plain:
            VStack(alignment: .leading, spacing: Space.s2) {
                heading
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }

    private var heading: some View {
        SectionHeading(title, description: description) { accessory }
    }
}

extension Panel where Accessory == EmptyView {
    init(
        _ title: String, description: String? = nil, variant: Variant = .card, wash: Wash? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title, description: description, variant: variant, wash: wash, accessory: { EmptyView() },
            content: content)
    }
}

/// A group of related items (facts, a summary) on its own Playground card, with no heading; on a wash when given.
struct Tray<Content: View>: View {
    var wash: Wash?
    @ViewBuilder var content: Content

    init(wash: Wash? = nil, @ViewBuilder content: () -> Content) {
        self.wash = wash
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) { content }
            .cardGround(wash)
    }
}

/// A 1 pt separator rule.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.separator).frame(height: Metrics.borderWidth).accessibilityHidden(true)
    }
}

/// A 1 pt vertical separator rule.
struct VerticalHairline: View {
    var body: some View {
        Rectangle().fill(Theme.separator).frame(width: Metrics.borderWidth).accessibilityHidden(true)
    }
}

// MARK: Grounds

/// What a component is drawn on: the lavender page surface, or the card of a `.card` panel or a `Tray`. Quiet
/// fills drawn on top (a hovered row, an id chip, a key cap) use the strong lavender fill, which stands clear of
/// both grounds in both appearances.
enum ComponentGround: Sendable {
    case surface, grouped

    /// The quiet fill on this ground.
    var quietFill: Color { Theme.fillStrong }

    /// The hex behind `quietFill`, for contrast checks.
    var quietFillToken: ColorToken { .fillStrong }

    /// The ground itself.
    var groundToken: ColorToken { self == .grouped ? GroupedSurface.fillToken : .surface }
}

private struct ComponentGroundKey: EnvironmentKey {
    static let defaultValue = ComponentGround.surface
}

private struct RecordRowOutdentKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The ground the current view is drawn on.
    var componentGround: ComponentGround {
        get { self[ComponentGroundKey.self] }
        set { self[ComponentGroundKey.self] = newValue }
    }

    /// How far a record row may reach past its container's leading and trailing edges, so its hover highlight
    /// spans a grouped section while its text lines up with the section's other content.
    var recordRowOutdent: CGFloat {
        get { self[RecordRowOutdentKey.self] }
        set { self[RecordRowOutdentKey.self] = newValue }
    }
}

/// The grouped ground: a Playground card. The raised fill inside a 2 pt ink outline on a hard 4 pt offset
/// shadow of the same ink, the lg radius and a 16 pt inset, in both appearances.
struct GroupedSurface: ViewModifier {
    nonisolated static let fillToken = ColorToken.surfaceRaised
    static let inset = Space.s4
    /// The gap a record row's highlight keeps from the section's edge.
    static let rowHighlightMargin = Space.s1Half

    func body(content: Content) -> some View {
        content
            .environment(\.componentGround, .grouped)
            .environment(\.recordRowOutdent, Self.inset - Self.rowHighlightMargin)
            .padding(Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .padding(.trailing, Metrics.shadowOffset)
            .padding(.bottom, Metrics.shadowOffset)
    }
}

extension View {
    /// Draws the content as one grouped section (the `.card` panel and `Tray` ground).
    func groupedSurface() -> some View { modifier(GroupedSurface()) }

    /// The grouped ground, or a Playroom card on `wash` when there is one.
    @ViewBuilder func cardGround(_ wash: Wash?) -> some View {
        if let wash { washCard(wash, inset: GroupedSurface.inset) } else { groupedSurface() }
    }
}
