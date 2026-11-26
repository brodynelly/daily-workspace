import SwiftUI

/// The date as Today's in-content title, with the day's counts beside it when there is room and under it when
/// there is not. The window title stays "Today".
struct TodayHeader: View {
    let title: String
    let stats: [TodayStat]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // The date's baseline on the counts' values, so a count with a reason under it hangs below.
            HStack(alignment: .firstTextBaseline, spacing: Space.s6) {
                heading.fixedSize()
                Spacer(minLength: 0)
                TodaySummary(stats: stats).fixedSize()
            }
            VStack(alignment: .leading, spacing: Space.s3) {
                heading
                TodaySummary(stats: stats)
            }
        }
    }

    private var heading: some View {
        Text(title)
            .textRole(.pageTitle, lineBox: false)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The day's counts as a compact row: each value over its term, hairlines between them. Counts are projections of
/// records, not evidence, so they are never toned; a count that cannot be read shows "—" and says why in words.
struct TodaySummary: View {
    let stats: [TodayStat]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 {
                    Divider().frame(height: Space.s8)
                }
                item(stat)
                    .padding(.leading, index == 0 ? 0 : Space.s4)
                    .padding(.trailing, index == stats.count - 1 ? 0 : Space.s4)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today summary counts")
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
        .fixedSize()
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
