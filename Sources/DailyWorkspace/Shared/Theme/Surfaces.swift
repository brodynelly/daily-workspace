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

/// The field ground: a clean raised fill inside a quiet `Theme.border` hairline that turns to `Theme.focusRing`
/// while focused. Disabled uses `Theme.surfaceDisabled` and a quiet edge, never opacity.
struct FieldSurfaceModifier: ViewModifier {
    var focused: Bool
    var enabled: Bool

    func body(content: Content) -> some View {
        content.surface(
            enabled ? Theme.field : Theme.surfaceDisabled,
            edge: !enabled ? Theme.border : focused ? Theme.focusRing : Theme.border,
            lineWidth: enabled ? Metrics.edgeWidth : Metrics.borderWidth)
    }
}

/// An elevated card surface: a raised fill inside a whisper-quiet 1 pt `Theme.edge` hairline with a soft ambient
/// macOS shadow that adapts to light and dark mode.
struct CardSurface: ViewModifier {
    var radius: CGFloat = Radius.lg
    var fill: Color = Theme.surfaceRaised
    var shadow: CGFloat = Metrics.shadowOffset

    func body(content: Content) -> some View {
        content.background {
            PlaygroundCardShape(radius: radius, fill: fill, shadow: shadow)
        }
    }
}

/// The card's drawing on its own: the fill with a soft ambient macOS shadow, then a quiet 1 pt hairline border.
struct PlaygroundCardShape: View {
    var radius: CGFloat = Radius.lg
    var fill: Color = Theme.surfaceRaised
    var edge: Color = Theme.edge
    var shadow: CGFloat = Metrics.shadowOffset

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let ambientOpacity = colorScheme == .dark ? 0.22 : 0.05
        let ambientRadius = shadow > 0 ? shadow : 8
        let ambientY = shadow > 0 ? shadow / 2 : 2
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
    func fieldSurface(focused: Bool, enabled: Bool = true) -> some View {
        modifier(FieldSurfaceModifier(focused: focused, enabled: enabled))
    }

    /// An elevated card: raised fill, quiet 1 pt hairline, and a soft ambient shadow.
    func cardSurface(
        radius: CGFloat = Radius.lg, fill: Color = Theme.surfaceRaised, shadow: CGFloat = Metrics.shadowOffset
    ) -> some View {
        modifier(CardSurface(radius: radius, fill: fill, shadow: shadow))
    }

    /// A card container around content that brings its own insets (a list, a grid, an editor).
    func cardContainer(
        inset: CGFloat = Space.s2, radius: CGFloat = Radius.lg, fill: Color = Theme.surfaceRaised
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
