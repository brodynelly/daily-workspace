import SwiftUI

/// Neutralized architectural washes: ultra-subtle near-neutral card grounds that keep every surface calm and
/// legible in both appearances without competing with content. Cobalt carries the blue accent with `Theme.inkOnAccent`.
enum Wash: CaseIterable, Hashable {
    case peach, butter, lilac, mint, sky, rose

    var token: ColorToken {
        switch self {
        case .peach: return .washPeach
        case .butter: return .washButter
        case .lilac: return .washLilac
        case .mint: return .washMint
        case .sky: return .washSky
        case .rose: return .washRose
        }
    }

    var color: Color { Self.colors[self] ?? Theme.surfaceRaised }

    /// The accent ground for a single hero highlight.
    static let cobalt = ColorToken.washCobalt.color

    /// A stable wash for a name (a project id, a lane, a domain): the same name always gets the same tint.
    static func stable(for name: String) -> Wash {
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return allCases[sum % allCases.count]
    }

    /// The wash for the nth item of an ordered set (board lanes left to right): neighbours never share one.
    static func ordered(_ index: Int) -> Wash { allCases[((index % allCases.count) + allCases.count) % allCases.count] }

    private static let colors: [Wash: Color] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.token.color) })
}

extension AppSection {
    /// The screen's subtle architectural wash.
    var wash: Wash {
        switch self {
        case .today: return .butter
        case .projects: return .sky
        case .openLoops: return .rose
        case .notes: return .mint
        case .calendar: return .peach
        case .assistant: return .lilac
        case .feed: return .sky
        case .mail: return .peach
        case .reminders: return .mint
        }
    }
}

/// An elevated card on a subtle wash ground, padded like a grouped section.
struct WashCard: ViewModifier {
    let fill: Color
    var inset: CGFloat = Space.s4

    func body(content: Content) -> some View {
        content
            .environment(\.componentGround, .grouped)
            .environment(\.recordRowOutdent, inset - GroupedSurface.rowHighlightMargin)
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(fill: fill)
            .padding(.trailing, Metrics.shadowOffset)
            .padding(.bottom, Metrics.shadowOffset)
    }
}

extension View {
    /// A card on a wash (or any ground colour).
    func washCard(_ fill: Color, inset: CGFloat = Space.s4) -> some View {
        modifier(WashCard(fill: fill, inset: inset))
    }

    /// A card on one of the architectural washes.
    func washCard(_ wash: Wash, inset: CGFloat = Space.s4) -> some View { washCard(wash.color, inset: inset) }
}
