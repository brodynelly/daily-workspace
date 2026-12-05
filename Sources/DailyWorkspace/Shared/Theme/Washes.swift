import SwiftUI

/// The Playroom washes: soft grounds for colourful cards (Today's tiles, the Projects list, board lanes and the
/// Expertise, Prompts and Roots cards). Each keeps the normal inks readable in both appearances; cobalt is the
/// loud one and takes `Theme.inkOnAccent`. A view picks a wash for a meaning (a screen, a stage, a project) and keeps
/// it, so colour stays a landmark rather than decoration.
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

    /// The loud ground for the one hero of a view.
    static let cobalt = ColorToken.washCobalt.color

    /// A stable wash for a name (a project id, a lane, a domain): the same name always gets the same colour.
    static func stable(for name: String) -> Wash {
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return allCases[sum % allCases.count]
    }

    /// The wash for the nth item of an ordered set (board lanes left to right): neighbours never share one.
    static func ordered(_ index: Int) -> Wash { allCases[((index % allCases.count) + allCases.count) % allCases.count] }

    private static let colors: [Wash: Color] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.token.color) })
}

extension AppSection {
    /// The screen's Playroom wash: the soft partner of its sidebar tile's colour, so a screen's cards and its tile
    /// read as one place (Open Loops pink, Notes green, Calendar orange, and so on).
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

/// A Playroom card: a wash ground inside the Playground outline and hard shadow, padded like a grouped section,
/// with room after it for the shadow.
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
    /// A Playroom card on a wash (or any ground colour).
    func washCard(_ fill: Color, inset: CGFloat = Space.s4) -> some View {
        modifier(WashCard(fill: fill, inset: inset))
    }

    /// A Playroom card on one of the washes.
    func washCard(_ wash: Wash, inset: CGFloat = Space.s4) -> some View { washCard(wash.color, inset: inset) }
}
