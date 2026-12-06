import AppKit
import SwiftUI

/// The one rounded surface every container draws: a fill, an optional edge on top of the content, the continuous
/// md radius. Callouts, fields, chips and selected rows are all this primitive with a role.
struct SurfaceModifier: ViewModifier {
    var fill: Color
    var edge: Color?
    var radius: CGFloat = Radius.md
    var lineWidth: CGFloat = Metrics.borderWidth

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay {
                if let edge {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(edge, lineWidth: lineWidth)
                }
            }
    }
}

/// Apps SDK UI 4-tier elevation scale, mapped to `colorScheme`-aware SwiftUI ambient shadows.
enum Elevation: Sendable {
    /// Segmented control thumb, selected sidebar pill, subtle buttons (`0 1px 2px`).
    case e100
    /// Default elevated cards and trays (`0 2px 4px`).
    case e200
    /// Prominent cards (`0 4px 8px`).
    case e300
    /// Popovers, menus, floating dialogs (`0 8px 16px`).
    case e400

    func radius() -> CGFloat {
        switch self {
        case .e100: return 2
        case .e200: return 4
        case .e300: return 8
        case .e400: return 16
        }
    }

    func yOffset() -> CGFloat {
        switch self {
        case .e100: return 1
        case .e200: return 2
        case .e300: return 4
        case .e400: return 8
        }
    }

    func opacity(for scheme: ColorScheme) -> Double {
        switch (self, scheme) {
        case (.e100, .dark): return 0.20
        case (.e100, _): return 0.08
        case (.e200, .dark): return 0.20
        case (.e200, _): return 0.06
        case (.e300, .dark): return 0.36
        case (.e300, _): return 0.10
        case (.e400, .dark): return 0.30
        case (.e400, _): return 0.12
        }
    }
}

/// Applies an Apps SDK UI elevation shadow that adapts to light and dark mode.
struct ElevationModifier: ViewModifier {
    var level: Elevation
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.shadow(
            color: Color.black.opacity(level.opacity(for: colorScheme)),
            radius: level.radius(),
            x: 0,
            y: level.yOffset()
        )
    }
}

/// The field ground: a clean raised fill inside a quiet `Theme.border` hairline that strengthens on hover and
/// turns to a crisp 1.5 pt `Theme.focusRing` while focused (or `Theme.danger` when invalid). Disabled uses
/// `Theme.surfaceDisabled` and a quiet edge, never opacity.
struct FieldSurfaceModifier: ViewModifier {
    var focused: Bool
    var enabled: Bool
    var hovered = false
    var invalid = false

    func body(content: Content) -> some View {
        let edgeColor: Color =
            if !enabled {
                Theme.border
            } else if invalid {
                Theme.danger
            } else if focused {
                Theme.focusRing
            } else if hovered {
                Theme.borderStrong
            } else {
                Theme.border
            }
        let lineWidth: CGFloat = (enabled && (focused || invalid)) ? 1.5 : Metrics.borderWidth
        content.surface(
            enabled ? Theme.field : Theme.surfaceDisabled,
            edge: edgeColor,
            radius: Radius.md,
            lineWidth: lineWidth)
    }
}

/// An elevated card surface: a raised fill inside a whisper-quiet 1 pt `Theme.edge` hairline with a soft ambient
/// `Elevation.e200` shadow that adapts to light and dark mode.
struct CardSurface: ViewModifier {
    var radius: CGFloat = Radius.card
    var fill: Color = Theme.surfaceRaised
    var shadow: CGFloat = Metrics.shadowOffset

    func body(content: Content) -> some View {
        content.background {
            PlaygroundCardShape(radius: radius, fill: fill, shadow: shadow)
        }
    }
}

/// The card's drawing on its own: the fill with an `Elevation.e200` ambient shadow, then a quiet 1 pt hairline.
struct PlaygroundCardShape: View {
    var radius: CGFloat = Radius.card
    var fill: Color = Theme.surfaceRaised
    var edge: Color = Theme.edge
    var shadow: CGFloat = Metrics.shadowOffset

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let ambientOpacity = Elevation.e200.opacity(for: colorScheme)
        let ambientRadius = shadow > 0 ? shadow : Elevation.e200.radius()
        let ambientY = shadow > 0 ? shadow / 2 : Elevation.e200.yOffset()
        ZStack {
            shape
                .fill(fill)
                .shadow(color: Color.black.opacity(ambientOpacity), radius: ambientRadius, x: 0, y: ambientY)
            shape.strokeBorder(edge, lineWidth: Metrics.edgeWidth)
        }
        .accessibilityHidden(true)
    }
}

/// AppKit colours the Notes editor draws with directly. New code uses `Theme`, `Radius`, `Space`, `Metrics` and
/// `TextRole`.
enum WorkspaceTheme {
    /// `--accent-text` for AppKit drawing (the caret and its particles): readable on the surface in both schemes.
    static var nativeAccent: NSColor { accentTextNSColor }

    private static let accentTextNSColor = ColorToken.accentText.nsColor
}

/// A view entering: an opacity fade at the standard duration, from transparent. Nothing else moves, and
/// it is instant under Reduce Motion. The previous view is already gone, so nothing shows behind it.
struct ViewEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    func body(content: Content) -> some View {
        content
            .opacity(entered || reduceMotion ? 1 : 0)
            .onAppear {
                guard !entered else { return }
                withAnimation(Motion.entrance(reduceMotion: reduceMotion)) { entered = true }
            }
    }
}

extension View {
    /// A rounded surface in a colour role, with an optional edge (1 pt unless given).
    func surface(
        _ fill: Color, edge: Color? = nil, radius: CGFloat = Radius.md, lineWidth: CGFloat = Metrics.borderWidth
    ) -> some View {
        modifier(SurfaceModifier(fill: fill, edge: edge, radius: radius, lineWidth: lineWidth))
    }

    /// The muted inset ground for previews, quotes and transcripts (no edge).
    func mutedSurface(radius: CGFloat = Radius.md) -> some View { surface(Theme.surfaceMuted, radius: radius) }

    /// The field ground for a custom input; pass its focus state and whether it accepts input.
    func fieldSurface(focused: Bool, enabled: Bool = true, hovered: Bool = false, invalid: Bool = false) -> some View {
        modifier(FieldSurfaceModifier(focused: focused, enabled: enabled, hovered: hovered, invalid: invalid))
    }

    /// An Apps SDK UI elevation shadow (`e100`…`e400`).
    func elevation(_ level: Elevation) -> some View { modifier(ElevationModifier(level: level)) }

    /// An elevated card: raised fill, quiet 1 pt hairline, and an `Elevation.e200` ambient shadow.
    func cardSurface(
        radius: CGFloat = Radius.card, fill: Color = Theme.surfaceRaised, shadow: CGFloat = Metrics.shadowOffset
    ) -> some View {
        modifier(CardSurface(radius: radius, fill: fill, shadow: shadow))
    }

    /// A card container around content that brings its own insets (a list, a grid, an editor).
    func cardContainer(
        inset: CGFloat = Space.s2, radius: CGFloat = Radius.card, fill: Color = Theme.surfaceRaised
    ) -> some View {
        padding(inset)
            .cardSurface(radius: radius, fill: fill)
            .padding(.trailing, Metrics.shadowOffset)
            .padding(.bottom, Metrics.shadowOffset)
    }

    func viewEntrance() -> some View { modifier(ViewEntrance()) }
}

/// The window's ground: the neutral canvas, edge to edge.
struct WorkspaceCanvas: View {
    var body: some View { Theme.surface.ignoresSafeArea() }
}
