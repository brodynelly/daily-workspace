import SwiftUI

/// The date and the day's counts at the top of the reading column. The window title stays "Today".
struct TodayHeader: View {
    let title: String
    let stats: [TodayStat]
    /// Opens the screen a count tile points at.
    var open: (AppSection) -> Void = { _ in }
    /// Optional shortcut to the Assistant, shown trailing on the heading row.
    var onAskAI: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                heading
                Spacer(minLength: 0)
                if let onAskAI {
                    TodayLink("Ask AI", accessibilityLabel: "Open Assistant", action: onAskAI)
                }
            }
            TodaySummary(stats: stats, open: open)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text(title)
            .textRole(.pageTitle, lineBox: false)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The day's counts as a compact adaptive row, each value over its term. Counts are projections of
/// records, not evidence, so they are never toned; a count that cannot be read shows "—" and says why in words.
/// A tile with a destination is a quiet button that opens the screen listing what it counts (Calendar or Open
/// Loops), so the summary is also the way in.
struct TodaySummary: View {
    let stats: [TodayStat]
    var open: (AppSection) -> Void = { _ in }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)], spacing: Space.s4) {
            ForEach(stats) { stat in
                tile(stat)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today summary counts")
    }

    @ViewBuilder private func tile(_ stat: TodayStat) -> some View {
        if let destination = stat.destination {
            Button {
                open(destination)
            } label: {
                item(stat).contentShape(Rectangle())
            }
            .buttonStyle(SummaryTileStyle())
            .help("Show in \(destination.title)")
            .accessibilityHint("Opens \(destination.title)")
        } else {
            item(stat)
        }
    }

    private func item(_ stat: TodayStat) -> some View {
        VStack(alignment: .leading, spacing: Space.sHalf) {
            Text(verbatim: stat.value)
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
            Text(stat.term)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            if let comparison = stat.comparison {
                Text(comparison)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: Metrics.controlMd, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TodaySummary.spoken(stat))
    }

    /// "Due today, 2", or "Events today, not available: Calendar isn't connected yet".
    static func spoken(_ stat: TodayStat) -> String {
        guard let comparison = stat.comparison else { return "\(stat.term), \(stat.value)" }
        return stat.value == "—"
            ? "\(stat.term), not available: \(comparison)" : "\(stat.term), \(stat.value), \(comparison)"
    }
}

/// A count tile as a button: no chrome, a quiet fill on hover and a dimmer label while pressed, so the row still
/// reads as a summary.
private struct SummaryTileStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, Space.s2)
            .padding(.vertical, Space.s1Half)
            .surface(
                configuration.isPressed ? Theme.softFillHover : (hovered ? Theme.softFill : .clear),
                radius: Radius.md
            )
            .padding(.horizontal, -Space.s2)
            .padding(.vertical, -Space.s1Half)
            .onHover { hovered = $0 }
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }
}
