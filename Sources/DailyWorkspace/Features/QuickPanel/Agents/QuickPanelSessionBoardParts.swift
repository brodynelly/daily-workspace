import AgentSessionsCore
import SwiftUI

/// The six headline numbers.
struct QuickPanelBoardTiles: View {
    let statistics: SessionStatistics
    let now: Int64
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        let totals = statistics.totals
        HStack(alignment: .top, spacing: 10) {
            tile(
                "tokens", QuickPanelAgentSessionRows.tokens(totals.tokens.total),
                "\(totals.responses) responses · avg "
                    + QuickPanelAgentSessionRows.tokens(Int64(statistics.averageTokensPerResponse ?? 0)))
            tile("cost", QuickPanelAgentSessionRows.cost(totals), costNote(totals))
            tile(
                "context", statistics.latestPromptTokens.map { QuickPanelAgentSessionRows.tokens($0) } ?? "—",
                contextNote, meter: statistics.contextFraction)
            tile(
                "cache", statistics.cacheHitRate.map { QuickPanelBoardFormat.percent($0) } ?? "—",
                "of prompt tokens read from cache", meter: statistics.cacheHitRate, inverted: true)
            tile(
                "active", QuickPanelBoardFormat.duration(statistics.activeMs),
                "of \(QuickPanelBoardFormat.duration(statistics.wallMs)) · last \(lastSeen)")
            tile("pace", pace, costPace)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var contextNote: String {
        guard let window = statistics.contextWindow else { return "latest prompt · window unknown" }
        return "of \(QuickPanelAgentSessionRows.tokens(window)) · peak "
            + QuickPanelAgentSessionRows.tokens(statistics.peakPromptTokens)
    }

    private var lastSeen: String {
        guard let last = statistics.lastMs else { return "never" }
        return QuickPanelBoardFormat.duration(max(0, now - last)) + " ago"
    }

    private var pace: String {
        statistics.outputPerActiveMinute.map { QuickPanelAgentSessionRows.tokens(Int64($0)) + "/min" } ?? "—"
    }

    private var costPace: String {
        guard let hourly = statistics.costPerActiveHour else { return "output per active minute" }
        return "output · " + QuickPanelAgentSessionRows.usd(hourly, statistics.totals.estimatedUSD > 0) + "/active h"
    }

    private func costNote(_ totals: UsageTotals) -> String {
        if totals.unpricedResponses > 0 { return "\(totals.unpricedResponses) responses without a price" }
        if totals.reportedUSD > 0 && totals.estimatedUSD == 0 { return "recorded by the agent" }
        return totals.estimatedUSD > 0 ? "API-equivalent estimate" : "no cost"
    }

    private func tile(
        _ title: String, _ value: String, _ note: String, meter: Double? = nil, inverted: Bool = false
    ) -> some View {
        QuickPanelMonitorBox(title: title, fill: true) {
            VStack(alignment: .leading, spacing: 5) {
                Text(value)
                    .panelMonoFont(19, weight: .semibold)
                    .foregroundStyle(Ink.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let meter {
                    QuickPanelMeter(fraction: meter, inverted: inverted).frame(height: 5)
                }
                Text(note)
                    .panelFont(11)
                    .foregroundStyle(Ink.meta)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Token classes with their share of all tokens and (for estimates) their cost.
struct QuickPanelBoardTokenMix: View {
    let statistics: SessionStatistics
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        let tokens = statistics.totals.tokens
        let costs = statistics.costs
        let total = max(1, Double(tokens.total))
        QuickPanelMonitorBox(
            title: "token mix", trailing: QuickPanelAgentSessionRows.tokens(tokens.total), fill: true
        ) {
            VStack(alignment: .leading, spacing: 5) {
                line("input", tokens.input, total, costs.input)
                line("cache read", tokens.cacheRead, total, costs.cacheRead)
                line("cache write", tokens.cacheWriteShort + tokens.cacheWriteLong, total, costs.cacheWrite)
                line("output", tokens.output, total, costs.output)
                HStack(spacing: 6) {
                    Text("  of which reasoning")
                        .panelFont(11)
                        .foregroundStyle(Ink.meta)
                        .frame(width: 115, alignment: .leading)
                    Text(QuickPanelAgentSessionRows.tokens(tokens.reasoning))
                        .panelMonoFont(11)
                        .foregroundStyle(Ink.meta)
                    Spacer(minLength: 0)
                }
                if costs.reportedUnsplit > 0 {
                    Text(
                        "Recorded cost \(QuickPanelAgentSessionRows.usd(costs.reportedUnsplit, false)) "
                            + "isn't split by class"
                    )
                    .panelFont(11)
                    .foregroundStyle(Ink.meta)
                }
            }
        }
    }

    private func line(_ label: String, _ count: Int64, _ total: Double, _ cost: Double) -> some View {
        let fraction = Double(count) / total
        return HStack(spacing: 6) {
            Text(label)
                .panelFont(11.5)
                .foregroundStyle(Ink.cyan)
                .frame(width: 115, alignment: .leading)
            QuickPanelMeter(fraction: fraction, tint: Ink.cyan)
                .frame(minWidth: 24)
                .frame(height: 6)
            Text(QuickPanelAgentSessionRows.tokens(count))
                .panelMonoFont(11)
                .foregroundStyle(Ink.primary)
                .frame(width: 58, alignment: .trailing)
            Text(QuickPanelBoardFormat.percent(fraction))
                .panelMonoFont(11)
                .foregroundStyle(Ink.meta)
                .frame(width: 48, alignment: .trailing)
            Text(cost > 0 ? QuickPanelAgentSessionRows.usd(cost, true) : "")
                .panelMonoFont(11)
                .foregroundStyle(Ink.gold)
                .frame(width: 62, alignment: .trailing)
        }
    }
}

/// A small table of usage groups (models, or the main thread and its sub-agents).
struct QuickPanelBoardGroups: View {
    let title: String
    let groups: [StatisticsGroup]
    let empty: String
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        QuickPanelMonitorBox(title: title, trailing: groups.isEmpty ? "" : "\(groups.count)", fill: true) {
            VStack(alignment: .leading, spacing: 4) {
                if groups.isEmpty || (groups.count == 1 && groups[0].label == "main" && title == "threads") {
                    Text(empty).panelFont(12).foregroundStyle(Ink.empty)
                } else {
                    ForEach(groups.prefix(8), id: \.label) { group in
                        HStack(spacing: 6) {
                            Text(group.label)
                                .panelFont(12)
                                .foregroundStyle(Ink.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(group.totals.responses)")
                                .panelMonoFont(11)
                                .foregroundStyle(Ink.meta)
                                .frame(width: 40, alignment: .trailing)
                            Text(QuickPanelAgentSessionRows.tokens(group.totals.tokens.total))
                                .panelMonoFont(11)
                                .foregroundStyle(Ink.footer)
                                .frame(width: 58, alignment: .trailing)
                            Text(QuickPanelAgentSessionRows.cost(group.totals))
                                .panelMonoFont(11)
                                .foregroundStyle(Ink.gold)
                                .frame(width: 66, alignment: .trailing)
                        }
                    }
                    if groups.count > 8 {
                        Text("+ \(groups.count - 8) more")
                            .panelFont(11)
                            .foregroundStyle(Ink.meta)
                    }
                }
            }
        }
    }
}

/// Identifiers, where it runs, how its state is known, its transcript, and the agent's rate limits.
struct QuickPanelBoardDetails: View {
    let data: QuickPanelSessionBoardData
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        QuickPanelMonitorBox(title: "details") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(QuickPanelBoardFormat.details(data).enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.0)
                            .panelFont(11.5, weight: .medium)
                            .foregroundStyle(Ink.cyan)
                            .frame(width: 110, alignment: .leading)
                        Text(item.1)
                            .panelMonoFont(11.5)
                            .foregroundStyle(Ink.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}
