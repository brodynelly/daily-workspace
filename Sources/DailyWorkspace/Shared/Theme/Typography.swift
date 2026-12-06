import AppKit
import CoreText
import SwiftUI

/// The main window's type roles use Apple's system face for reading and its monospaced system face for identities.
enum TextRole: CaseIterable {
    /// 26 / 30 extra bold, display. An in-content title, only where it adds information the window title lacks
    /// (Today's greeting, a selected record's name). The screen's name belongs in the window title.
    case pageTitle
    /// 16 / 20 bold, display. A section or panel heading.
    case sectionTitle
    /// 28 / 32 extra bold, display. A count's value.
    case metric
    /// 15 / 18 extra bold, display. The sidebar's app name.
    case wordmark
    /// 13 / 17 semibold. Emphasised body text, a record's title.
    case bodyStrong
    /// 13 / 17 regular. The default text.
    case body
    /// 12 / 16 regular: meta lines, records and callouts.
    case bodySmall
    /// 13 / 17 semibold: labels and controls.
    case label
    /// 11 / 14 regular: secondary detail.
    case caption
    /// 11 / 14 bold: small group labels and badges.
    case overline
    /// 12 / 16 regular, monospaced: paths, ids and hashes.
    case mono
    /// 11 / 14 regular, monospaced: short ids, tool arguments, diffs and file previews.
    case monoCaption

    enum Family { case display, text, mono }

    var size: CGFloat {
        switch self {
        case .metric: return 28
        case .pageTitle: return 26
        case .sectionTitle: return 16
        case .wordmark: return 15
        case .bodyStrong, .body, .label: return 13
        case .bodySmall, .mono: return 12
        case .caption, .overline, .monoCaption: return 11
        }
    }

    /// The line box in points.
    var lineHeightPoints: CGFloat {
        switch self {
        case .metric: return 32
        case .pageTitle: return 30
        case .sectionTitle: return 20
        case .wordmark: return 18
        case .bodyStrong, .body, .label: return 17
        case .bodySmall, .mono: return 16
        case .caption, .overline, .monoCaption: return 14
        }
    }

    /// The line box as a multiple of the size.
    var lineHeight: CGFloat { lineHeightPoints / size }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .metric, .wordmark, .sectionTitle: return .semibold
        case .overline: return .bold
        case .bodyStrong, .label: return .semibold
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
