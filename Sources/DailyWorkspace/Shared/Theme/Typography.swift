import AppKit
import CoreText
import SwiftUI

/// The main window's type roles follow the OpenAI Apps SDK UI scale in Apple's system face (SF Pro) and
/// monospaced system face (SF Mono) for identities. Semibold (600) is the de facto bold; controls use medium (500).
enum TextRole: CaseIterable {
    /// 24 / 28 semibold (`heading-lg`). An in-content title, only where it adds information the window title lacks
    /// (Today's greeting, a selected record's name). The screen's name belongs in the window title.
    case pageTitle
    /// 16 / 24 semibold (`heading-xs`). A section or panel heading.
    case sectionTitle
    /// 28 / 34 semibold. A count's value.
    case metric
    /// 15 / 20 semibold. The sidebar's app name.
    case wordmark
    /// 14 / 20 semibold (`text-sm` strong). Emphasised body text, a record's title.
    case bodyStrong
    /// 14 / 20 regular (`text-sm`). The default UI and list copy.
    case body
    /// 12 / 18 regular (`text-xs`). Meta lines, descriptions and secondary detail.
    case bodySmall
    /// 14 / 20 medium (`control-md` + `button-font-weight`). Labels, buttons and interactive controls.
    case label
    /// 11 / 14 regular. Compact hints and keycaps.
    case caption
    /// 11 / 14 semibold. Small group labels and badges.
    case overline
    /// 12 / 18 regular, monospaced. Paths, ids, hashes and code blocks.
    case mono
    /// 11 / 14 regular, monospaced. Short ids, tool arguments, diffs and keycaps.
    case monoCaption

    enum Family { case display, text, mono }

    var size: CGFloat {
        switch self {
        case .metric: return 28
        case .pageTitle: return 24
        case .sectionTitle: return 16
        case .wordmark: return 15
        case .bodyStrong, .body, .label: return 14
        case .bodySmall, .mono: return 12
        case .caption, .overline, .monoCaption: return 11
        }
    }

    /// The line box in points.
    var lineHeightPoints: CGFloat {
        switch self {
        case .metric: return 34
        case .pageTitle: return 28
        case .sectionTitle: return 24
        case .wordmark: return 20
        case .bodyStrong, .body, .label: return 20
        case .bodySmall, .mono: return 18
        case .caption, .overline, .monoCaption: return 14
        }
    }

    /// The line box as a multiple of the size.
    var lineHeight: CGFloat { lineHeightPoints / size }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .metric, .wordmark, .sectionTitle, .bodyStrong, .overline: return .semibold
        case .label: return .medium
        case .body, .bodySmall, .caption, .mono, .monoCaption: return .regular
        }
    }

    var family: Family {
        switch self {
        case .pageTitle, .sectionTitle, .metric, .wordmark: return .text
        case .mono, .monoCaption: return .mono
        default: return .text
        }
    }

    /// The SwiftUI font for this role.
    var font: Font { Self.resolved[self]?.font ?? .system(size: size, weight: weight) }

    /// Extra space between lines so a line box is `lineHeightPoints`, never less than the font's own.
    var leading: CGFloat { Self.resolved[self]?.leading ?? 0 }

    private struct Resolved {
        let font: Font
        let leading: CGFloat
    }

    private static let resolved: [TextRole: Resolved] = Dictionary(
        uniqueKeysWithValues: allCases.map { role in
            let nsFont = role.makeNSFont()
            let natural = nsFont.ascender - nsFont.descender + nsFont.leading
            return (role, Resolved(font: Font(nsFont as CTFont), leading: max(0, role.lineHeightPoints - natural)))
        })

    func makeNSFont() -> NSFont {
        let nsWeight: NSFont.Weight
        switch weight {
        case .heavy: nsWeight = .heavy
        case .bold: nsWeight = .bold
        case .semibold: nsWeight = .semibold
        case .medium: nsWeight = .medium
        default: nsWeight = .regular
        }
        switch family {
        case .display, .text: return .systemFont(ofSize: size, weight: nsWeight)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: nsWeight)
        }
    }
}

/// Applies a type role: font and line height (half the extra leading above and below the box). Colour stays
/// with the caller.
struct TextRoleModifier: ViewModifier {
    let role: TextRole
    var lineBox: Bool

    func body(content: Content) -> some View {
        content
            .font(role.font)
            .lineSpacing(role.leading)
            .padding(.vertical, lineBox ? role.leading / 2 : 0)
    }
}

extension View {
    /// Sets a type role. `lineBox: false` drops the half-leading padding for tight rows (badges, buttons).
    func textRole(_ role: TextRole, lineBox: Bool = true) -> some View {
        modifier(TextRoleModifier(role: role, lineBox: lineBox))
    }
}
