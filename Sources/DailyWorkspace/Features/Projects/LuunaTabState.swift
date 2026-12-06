import DailyCore
import SwiftUI

/// What a Projects tab shows in place of its content when its read has no value to show: reading, never read,
/// a read that succeeded with nothing in it, or why it failed. Each state reads differently, so an unreachable
/// runtime is never shown as "nothing here".
struct LuunaTabState<Value>: View {
    let name: String
    let observation: LuunaObservation<Value>
    let emptyTitle: String
    let emptyDescription: String
    let symbol: String

    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        Page(width: .fill) {
            switch observation.state {
            case .empty:
                EmptyState(emptyTitle, description: emptyDescription, systemImage: symbol)
            case .unavailable(.notChecked):
                EmptyState("Reading \(name.lowercased())…", systemImage: symbol)
            default:
                let words = LuunaStatusWords.describe(observation.state, origin: luuna.origin)
                EmptyState(
                    "\(name) could not be read", description: Self.sentence(words.text), systemImage: symbol,
                    tone: words.tone)
            }
        }
    }

    private static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst() + (text.hasSuffix("?") || text.hasSuffix(")") ? "" : ".")
    }
}

/// The quiet observed line under a tab's content ("Board last observed 10:42", or stale).
struct LuunaTabFooter<Value>: View {
    let name: String
    let observation: LuunaObservation<Value>

    var body: some View {
        LuunaWorkNote(name: name, observation: observation)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s2)
    }
}

/// Project content beside its details, stacked into independently scrolling panes at narrow widths.
struct TabDetailSplit<Main: View, Side: View>: View {
    var sideWidth: CGFloat = 320
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side

    var body: some View {
        GeometryReader { geometry in
            let stacked = geometry.size.width < 760
            let layout =
                stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                main
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .frame(width: stacked ? geometry.size.width : nil)
                    .clipped()
                if stacked { Hairline() } else { VerticalHairline() }
                side
                    .frame(
                        width: stacked ? geometry.size.width : sideWidth,
                        height: stacked ? min(180, geometry.size.height * 0.4) : nil
                    )
                    .frame(maxHeight: stacked ? nil : .infinity, alignment: .top)
                    .clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

/// A labelled block in a tab's detail column: a small heading, then its content.
struct DetailBlock<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1Half) {
            Text(title)
                .textRole(.overline, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .accessibilityAddTraits(.isHeader)
            content
                .textRole(.body, lineBox: false)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
