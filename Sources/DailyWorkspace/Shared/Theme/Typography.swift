import AppKit
import CoreText
import SwiftUI

/// The main window's type roles in the Playground faces: Bricolage Grotesque for titles and counts (`display`),
/// DM Sans for text (`text`) and DM Mono for identities (`mono`), all bundled under `Resources/Fonts` (SIL OFL 1.1).
/// Where a face is not registered (`swift run`, most tests) the role falls back to the system font at the same
/// size and weight, so layout never depends on the bundle. Variable faces take their optical size from the role's
/// size, as the web mockup does.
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
        case .pageTitle, .metric, .wordmark: return .heavy
        case .sectionTitle, .overline: return .bold
        case .bodyStrong, .label: return .semibold
        case .body, .bodySmall, .caption, .mono, .monoCaption: return .regular
        }
    }

    var family: Family {
        switch self {
        case .pageTitle, .sectionTitle, .metric, .wordmark: return .display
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

    private func makeNSFont() -> NSFont {
        let nsWeight: NSFont.Weight
        switch weight {
        case .heavy: nsWeight = .heavy
        case .bold: nsWeight = .bold
        case .semibold: nsWeight = .semibold
        case .medium: nsWeight = .medium
        default: nsWeight = .regular
        }
        if let bundled = PlaygroundFonts.font(family, size: size, weight: nsWeight) { return bundled }
        switch family {
        case .display, .text: return .systemFont(ofSize: size, weight: nsWeight)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: nsWeight)
        }
    }
}

/// The bundled Playground faces, looked up by family. Returns nil when a face is not registered for the process,
/// so the caller can fall back to the system font.
enum PlaygroundFonts {
    static func familyName(_ family: TextRole.Family) -> String {
        switch family {
        case .display: return "Bricolage Grotesque"
        case .text: return "DM Sans"
        case .mono: return "DM Mono"
        }
    }

    /// The face at this size and weight: a variable face gets its `wght` axis from the weight and its `opsz` axis
    /// from the size (each clamped to the axis); a static face (DM Mono) is matched by weight.
    static func font(_ family: TextRole.Family, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let name = familyName(family)
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: name, .traits: [NSFontDescriptor.TraitKey.weight: weight],
        ])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == name else { return nil }
        let axes = (CTFontCopyVariationAxes(font) as? [[String: Any]]) ?? []
        guard !axes.isEmpty else { return font }
        var variation: [NSNumber: NSNumber] = [:]
        for axis in axes {
            guard let id = axis[kCTFontVariationAxisIdentifierKey as String] as? Int,
                let low = axis[kCTFontVariationAxisMinimumValueKey as String] as? Double,
                let high = axis[kCTFontVariationAxisMaximumValueKey as String] as? Double
            else { continue }
            let value: Double
            switch id {
            case weightAxis: value = cssWeight(weight)
            case opticalSizeAxis: value = Double(size)
            default: continue
            }
            variation[NSNumber(value: id)] = NSNumber(value: min(max(value, low), high))
        }
        let varied = font.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variation
        ])
        return NSFont(descriptor: varied, size: size) ?? font
    }

    /// The CSS weight (100…900) for an AppKit weight.
    static func cssWeight(_ weight: NSFont.Weight) -> Double {
        switch weight {
        case .heavy, .black: return 800
        case .bold: return 700
        case .semibold: return 600
        case .medium: return 500
        default: return 400
        }
    }

    private static let weightAxis = 0x7767_6874  // 'wght'
    private static let opticalSizeAxis = 0x6F70_737A  // 'opsz'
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
