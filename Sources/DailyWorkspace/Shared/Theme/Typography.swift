import AppKit
import SwiftUI

/// The main window's type roles on the macOS scale: size, line height and weight, all in the system font
/// (SF Pro), with identities in the system monospaced font. The case names are the old Luuna roles so call
/// sites keep compiling; their sizes follow the macOS text styles (body 13, callout 12, caption 11, title 22).
/// Tracking is the system default. Outfit is no longer used by the main window (the Quick Panel keeps its own
/// fonts).
enum TextRole: CaseIterable {
    /// 22 / 26 semibold. An in-content title, only where it adds information the window title lacks
    /// (Today's date, a selected record's name). The screen's name belongs in the window title.
    case pageTitle
    /// 15 / 20 semibold. A section or panel heading.
    case sectionTitle
    /// 22 / 26 semibold. A count's value.
    case metric
    /// 13 / 16 semibold. Kept for old call sites; the shell no longer draws a wordmark.
    case wordmark
    /// 13 / 16 semibold. Emphasised body text, a record's title.
    case bodyStrong
    /// 13 / 16 regular. The default text (macOS body).
    case body
    /// 12 / 15 regular: meta lines, records and callouts (macOS callout).
    case bodySmall
    /// 13 / 16 medium: labels and controls.
    case label
    /// 11 / 14 regular: secondary detail (macOS caption).
    case caption
    /// 11 / 14 semibold: small group labels.
    case overline
    /// 12 / 16 regular, monospaced: paths, ids and hashes.
    case mono
    /// 11 / 14 regular, monospaced: short ids, tool arguments, diffs and file previews.
    case monoCaption

    enum Family { case text, mono }

    var size: CGFloat {
        switch self {
        case .pageTitle, .metric: return 22
        case .sectionTitle: return 15
        case .wordmark, .bodyStrong, .body, .label: return 13
        case .bodySmall, .mono: return 12
        case .caption, .overline, .monoCaption: return 11
        }
    }

    /// The line box in points, from the macOS text styles.
    var lineHeightPoints: CGFloat {
        switch self {
        case .pageTitle, .metric: return 26
        case .sectionTitle: return 20
        case .wordmark, .bodyStrong, .body, .label, .mono: return 16
        case .bodySmall: return 15
        case .caption, .overline, .monoCaption: return 14
        }
    }

    /// The line box as a multiple of the size.
    var lineHeight: CGFloat { lineHeightPoints / size }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .sectionTitle, .metric, .wordmark, .bodyStrong, .overline: return .semibold
        case .label: return .medium
        case .body, .bodySmall, .caption, .mono, .monoCaption: return .regular
        }
    }

    var family: Family { self == .mono || self == .monoCaption ? .mono : .text }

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

    private func makeNSFont() -> NSFont {
        let nsWeight: NSFont.Weight
        switch weight {
        case .semibold: nsWeight = .semibold
        case .medium: nsWeight = .medium
        default: nsWeight = .regular
        }
        switch family {
        case .text: return .systemFont(ofSize: size, weight: nsWeight)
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
