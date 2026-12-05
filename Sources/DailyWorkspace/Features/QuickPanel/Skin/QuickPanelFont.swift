import AppKit
import SwiftUI

/// The Quick Panel type scale. Every panel view sizes text through one of these roles with
/// `.panelText(_:weight:)`, so this table alone sets the whole panel's proportions (Raycast-style: a large search
/// field, 14 pt rows with 13 pt subtitles, quiet 11 pt section labels and tags). Do not pass numeric sizes to
/// `panelFont` or `.system(size:)` in a view; `QuickPanelDesignTokenTests` fails on them. The Interface Size
/// setting and ⌘+ / ⌘- scale the rendered panel, not these sizes.
enum PanelText: CaseIterable {
    /// Hero numbers on stat tiles (26 semibold, tabular digits).
    case display
    /// Secondary numbers on tiles, meters and graphs (15 semibold, tabular digits).
    case metric
    /// The search field and the AI composer (18 regular).
    case search
    /// Page, pane-detail and card headings (15 semibold).
    case title
    /// Emphasised row titles and card headings (14 semibold).
    case headline
    /// Row titles, list text, prose (14 regular).
    case body
    /// Row subtitles and secondary lines (13 regular).
    case subtitle
    /// Accessories, metadata, footer and tab labels (12 regular).
    case callout
    /// Section labels above lists and tile labels (11 semibold).
    case section
    /// Captions, hints, axis labels (11 regular).
    case caption
    /// Status tags and count badges (11 medium).
    case tag
    /// Key cap glyphs (11 medium).
    case keycap
    /// Code, commands, paths and terminal output in previews (12 monospaced).
    case code
    /// Ids, hashes and small numeric columns (11 monospaced).
    case codeSmall

    var size: CGFloat {
        switch self {
        case .display: 26
        case .search: 18
        case .metric, .title: 15
        case .headline, .body: 14
        case .subtitle: 13
        case .callout, .code: 12
        case .section, .caption, .tag, .keycap, .codeSmall: 11
        }
    }

    var weight: Font.Weight {
        switch self {
        case .display, .metric, .title, .headline, .section: .semibold
        case .tag, .keycap: .medium
        case .search, .body, .subtitle, .callout, .caption, .code, .codeSmall: .regular
        }
    }

    var isMonospaced: Bool { self == .code || self == .codeSmall }
    var hasTabularDigits: Bool { self == .display || self == .metric }

    /// The role's SwiftUI font. Proportional roles honour the panel font preference (`quickPanelFont`).
    func font(preferred: String = "System", weight override: Font.Weight? = nil) -> Font {
        let weight = override ?? self.weight
        if isMonospaced { return PascalType.monoFont(size, weight: weight) }
        let font = PascalType.font(size, preferred: preferred).weight(weight)
        return hasTabularDigits ? font.monospacedDigit() : font
    }

    /// The role's AppKit font, for text views and attributed strings drawn by AppKit.
    func nsFont(weight override: Font.Weight? = nil) -> NSFont {
        let weight = (override ?? self.weight).nsWeight
        if isMonospaced { return .monospacedSystemFont(ofSize: size, weight: weight) }
        if hasTabularDigits { return .monospacedDigitSystemFont(ofSize: size, weight: weight) }
        return .systemFont(ofSize: size, weight: weight)
    }
}

/// SF Symbol sizes matched to the text beside them. Apply with `.panelIcon(_:)`.
enum PanelIcon: CaseIterable {
    /// Disclosure chevrons and the glyphs inside tags and toasts (9 semibold).
    case micro
    /// Glyphs beside 11–12 pt text: tab icons, small buttons (11 semibold).
    case small
    /// Glyphs beside body text and inside 24 pt buttons (13 medium).
    case inline
    /// The search glass and row-leading symbols (16 regular).
    case leading
    /// Empty and unavailable states (28 light).
    case hero

    var size: CGFloat {
        switch self {
        case .micro: 9
        case .small: 11
        case .inline: 13
        case .leading: 16
        case .hero: 28
        }
    }

    var weight: Font.Weight {
        switch self {
        case .micro, .small: .semibold
        case .inline: .medium
        case .leading: .regular
        case .hero: .light
        }
    }

    var font: Font { .system(size: size, weight: weight) }
}

extension Font.Weight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

private struct QuickPanelFontKey: EnvironmentKey {
    static let defaultValue = "System"
}

extension EnvironmentValues {
    /// The panel's configured font name, set once at the panel root so every view matches.
    var quickPanelFont: String {
        get { self[QuickPanelFontKey.self] }
        set { self[QuickPanelFontKey.self] = newValue }
    }
}

/// A type role in the panel font, using the macOS system sans font by default.
private struct PanelTextModifier: ViewModifier {
    @Environment(\.quickPanelFont) private var name
    let role: PanelText
    let weight: Font.Weight?

    func body(content: Content) -> some View {
        content.font(role.font(preferred: name, weight: weight))
    }
}

/// The panel font at a raw size. Only the theme files use this; views use `.panelText(_:)`.
private struct QuickPanelFontModifier: ViewModifier {
    @Environment(\.quickPanelFont) private var name
    let size: CGFloat
    let weight: Font.Weight?

    func body(content: Content) -> some View {
        let font = PascalType.font(size, preferred: name)
        content.font(weight.map { font.weight($0) } ?? font)
    }
}

extension View {
    /// Sets text in one of the panel's type roles (`PanelText`), optionally at another weight.
    func panelText(_ role: PanelText, weight: Font.Weight? = nil) -> some View {
        modifier(PanelTextModifier(role: role, weight: weight))
    }

    /// Sizes an SF Symbol to one of the panel's icon roles (`PanelIcon`).
    func panelIcon(_ role: PanelIcon) -> some View {
        font(role.font)
    }

    /// Raw-size panel font. Views should use `.panelText(_:)`; `QuickPanelDesignTokenTests` rejects numeric sizes
    /// outside the theme files.
    func panelFont(_ size: CGFloat, weight: Font.Weight? = nil) -> some View {
        modifier(QuickPanelFontModifier(size: size, weight: weight))
    }

    /// Raw-size monospaced font. Views should use `.panelText(.code)` or `.panelText(.codeSmall)`.
    func panelMonoFont(_ size: CGFloat, weight: Font.Weight? = nil) -> some View {
        font(PascalType.monoFont(size, weight: weight))
    }
}
