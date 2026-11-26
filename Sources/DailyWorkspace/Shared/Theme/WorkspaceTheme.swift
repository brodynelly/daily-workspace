import AppKit
import SwiftUI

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
    func viewEntrance() -> some View { modifier(ViewEntrance()) }
}
