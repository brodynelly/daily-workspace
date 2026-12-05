import SwiftUI

/// A section heading row: the section title (`TextRole.sectionTitle`, the system font), then descriptor chips,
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

/// A titled section of a screen, drawn the way a macOS grouped form draws its sections.
/// - `card`: the heading, then the content on a grouped ground (the quiet fill, a separator hairline, 8 pt
///   radius, 12 pt inset). No shadow, no hover, no dimming.
/// - `subpanel`: ruled off with a top hairline (inside a card or a detail column), 12 pt gap.
/// - `plain`: no chrome, 8 pt gap.
struct Panel<Accessory: View, Content: View>: View {
    enum Variant { case card, subpanel, plain }

    let title: String
    var description: String?
    var variant: Variant = .card
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        _ title: String, description: String? = nil, variant: Variant = .card,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.description = description
        self.variant = variant
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        switch variant {
        case .card:
            VStack(alignment: .leading, spacing: Space.s2) {
                heading
                VStack(alignment: .leading, spacing: Space.s3) { content }
                    .groupedSurface()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        _ title: String, description: String? = nil, variant: Variant = .card,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, description: description, variant: variant, accessory: { EmptyView() }, content: content)
    }
}

/// A quiet group of related items (facts, a summary) on the grouped ground, like one section of a macOS grouped
/// form.
struct Tray<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) { content }
            .groupedSurface()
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

/// What a component is drawn on: the page surface, or the grouped ground of a `.card` panel or a `Tray`. Quiet
/// fills drawn on top (a hovered row, an id chip, a key cap) take one step up from their ground, so a fill
/// never vanishes into the ground it sits on.
enum ComponentGround: Sendable {
    case surface, grouped

    /// The quiet fill on this ground.
    var quietFill: Color { self == .grouped ? Theme.fillStrong : Theme.fill }

    /// The hex behind `quietFill`, for contrast checks.
    var quietFillToken: ColorToken { self == .grouped ? .fillStrong : .fill }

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

/// The grouped ground: a macOS grouped form section. The quiet fill role with a separator hairline, the md
/// radius and a 12 pt inset. Never a shadow, in either appearance.
struct GroupedSurface: ViewModifier {
    nonisolated static let fillToken = ColorToken.fill
    static let inset = Space.s3
    /// The gap a record row's highlight keeps from the section's edge.
    static let rowHighlightMargin = Space.s1

    func body(content: Content) -> some View {
        content
            .environment(\.componentGround, .grouped)
            .environment(\.recordRowOutdent, Self.inset - Self.rowHighlightMargin)
            .padding(Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.fill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth)
                    }
            }
    }
}

extension View {
    /// Draws the content as one grouped section (the `.card` panel and `Tray` ground).
    func groupedSurface() -> some View { modifier(GroupedSurface()) }
}
