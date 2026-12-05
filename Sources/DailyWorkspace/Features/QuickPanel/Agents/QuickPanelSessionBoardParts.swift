import AgentSessionsCore
import SwiftUI

/// Tiles in equal columns at least `minimum` wide, as many as fit and balanced across rows (six tiles that fit
/// four to a row become two rows of three), `spacing` apart. Every tile in a row is given the row's tallest
/// height, so tiles that fill their frame line their captions up.
struct QuickPanelTileGrid: Layout {
    var minimum: CGFloat = 120
    var spacing: CGFloat = PascalMetrics.cardSpacing

    private func grid(_ width: CGFloat, count: Int) -> (columns: Int, width: CGFloat) {
        let fit = max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
        let rows = max(1, (count + fit - 1) / fit)
        let columns = max(1, (count + rows - 1) / rows)
        return (columns, max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)))
    }

    private func rowHeights(_ subviews: Subviews, columns: Int, width: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
                .max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? max(0, CGFloat(subviews.count) * (minimum + spacing) - spacing)
        let layout = grid(width, count: subviews.count)
        let heights = rowHeights(subviews, columns: layout.columns, width: layout.width)
        return CGSize(width: width, height: heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = grid(bounds.width, count: subviews.count)
        var y = bounds.minY
        for (row, height) in rowHeights(subviews, columns: layout.columns, width: layout.width).enumerated() {
            for column in 0..<layout.columns where row * layout.columns + column < subviews.count {
                subviews[row * layout.columns + column].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (layout.width + spacing), y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: layout.width, height: height))
            }
            y += height + spacing
        }
    }
}

/// A stat tile: a quiet sentence-case label, a hero number (with an optional unit), an optional meter or graph,
/// and a tertiary caption pinned to the bottom so captions line up across a row.
struct QuickPanelStatTile<Accessory: View>: View {
    let label: String
    let value: String
    var unit = ""
    var note = ""
    var tint: Color = PascalInk.title
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .panelText(.section)
                .foregroundStyle(PascalInk.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .panelText(.display)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .panelText(.callout)
                        .foregroundStyle(PascalInk.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            accessory
            Spacer(minLength: 0)
            if !note.isEmpty {
                Text(note)
                    .panelText(.caption)
                    .foregroundStyle(PascalInk.tertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(PascalMetrics.paneInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous).fill(PascalInk.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(PascalInk.subtleRule, lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
    }
}

extension QuickPanelStatTile where Accessory == EmptyView {
    init(label: String, value: String, unit: String = "", note: String = "", tint: Color = PascalInk.title) {
        self.init(label: label, value: value, unit: unit, note: note, tint: tint) { EmptyView() }
    }
}

/// The six headline numbers, as adaptive stat tiles.
struct QuickPanelBoardTiles: View {
    let statistics: SessionStatistics
    let now: Int64

    var body: some View {
        let totals = statistics.totals
        QuickPanelTileGrid(minimum: 120) {
            QuickPanelStatTile(
                label: "Tokens", value: QuickPanelAgentSessionRows.tokens(totals.tokens.total),
                note: "\(totals.responses) responses · avg "
                    + QuickPanelAgentSessionRows.tokens(Int64(statistics.averageTokensPerResponse ?? 0)))
            QuickPanelStatTile(label: "Cost", value: QuickPanelAgentSessionRows.cost(totals), note: costNote(totals))
            QuickPanelStatTile(
                label: "Context",
                value: statistics.latestPromptTokens.map { QuickPanelAgentSessionRows.tokens($0) } ?? "—",
                note: contextNote
            ) { meter(statistics.contextFraction) }
            QuickPanelStatTile(
                label: "Cache", value: statistics.cacheHitRate.map { QuickPanelBoardFormat.percent($0) } ?? "—",
                note: "of prompt tokens read from cache"
            ) { meter(statistics.cacheHitRate, inverted: true) }
            QuickPanelStatTile(
                label: "Active", value: QuickPanelBoardFormat.duration(statistics.activeMs),
                note: "of \(QuickPanelBoardFormat.duration(statistics.wallMs)) · last \(lastSeen)")
            QuickPanelStatTile(
                label: "Pace",
                value: statistics.outputPerActiveMinute.map { QuickPanelAgentSessionRows.tokens(Int64($0)) } ?? "—",
                unit: statistics.outputPerActiveMinute == nil ? "" : "/min", note: costPace)
        }
    }

    @ViewBuilder
    private func meter(_ fraction: Double?, inverted: Bool = false) -> some View {
        if let fraction {
            QuickPanelMeter(fraction: fraction, inverted: inverted).frame(height: 4)
        }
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

    private var costPace: String {
        guard let hourly = statistics.costPerActiveHour else { return "output per active minute" }
        return "output · " + QuickPanelAgentSessionRows.usd(hourly, statistics.totals.estimatedUSD > 0) + "/active h"
    }

    private func costNote(_ totals: UsageTotals) -> String {
        if totals.unpricedResponses > 0 { return "\(totals.unpricedResponses) responses without a price" }
        if totals.reportedUSD > 0 && totals.estimatedUSD == 0 { return "recorded by the agent" }
        return totals.estimatedUSD > 0 ? "API-equivalent estimate" : "no cost"
    }
}

/// Token classes with their share of all tokens and (for estimates) their cost.
struct QuickPanelBoardTokenMix: View {
    let statistics: SessionStatistics
    private typealias Ink = QuickPanelPascalSkin.Ink
    private static let labelWidth: CGFloat = 100
    private static let tokenWidth: CGFloat = 52
    private static let shareWidth: CGFloat = 48
    private static let costWidth: CGFloat = 60

    var body: some View {
        let tokens = statistics.totals.tokens
        let costs = statistics.costs
        let total = max(1, Double(tokens.total))
        QuickPanelFrameBox(title: "Token mix", trailing: QuickPanelAgentSessionRows.tokens(tokens.total)) {
            VStack(alignment: .leading, spacing: 6) {
                line("Input", tokens.input, total, costs.input)
                line("Cache read", tokens.cacheRead, total, costs.cacheRead)
                line("Cache write", tokens.cacheWriteShort + tokens.cacheWriteLong, total, costs.cacheWrite)
                line("Output", tokens.output, total, costs.output)
                HStack(spacing: 8) {
                    Text("of which reasoning")
                        .panelText(.caption)
                        .foregroundStyle(Ink.tertiary)
                        .frame(width: Self.labelWidth, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(QuickPanelAgentSessionRows.tokens(tokens.reasoning))
                        .panelText(.codeSmall)
                        .foregroundStyle(Ink.tertiary)
                        .frame(width: Self.tokenWidth, alignment: .trailing)
                    Color.clear.frame(width: Self.shareWidth + Self.costWidth + 8, height: 1)
                }
                if costs.reportedUnsplit > 0 {
                    Text(
                        "Recorded cost \(QuickPanelAgentSessionRows.usd(costs.reportedUnsplit, false)) "
                            + "isn't split by class"
                    )
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
                }
            }
        }
    }

    private func line(_ label: String, _ count: Int64, _ total: Double, _ cost: Double) -> some View {
        let fraction = Double(count) / total
        return HStack(spacing: 8) {
            Text(label)
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .frame(width: Self.labelWidth, alignment: .leading)
            QuickPanelMeter(fraction: fraction, tint: Ink.cyan)
                .frame(minWidth: 24)
                .frame(height: 4)
            Text(QuickPanelAgentSessionRows.tokens(count))
                .panelText(.codeSmall)
                .foregroundStyle(Ink.primary)
                .frame(width: Self.tokenWidth, alignment: .trailing)
            Text(QuickPanelBoardFormat.percent(fraction))
                .panelText(.codeSmall)
                .foregroundStyle(Ink.tertiary)
                .frame(width: Self.shareWidth, alignment: .trailing)
            Text(cost > 0 ? QuickPanelAgentSessionRows.usd(cost, true) : "")
                .panelText(.codeSmall)
                .foregroundStyle(Ink.gold)
                .frame(width: Self.costWidth, alignment: .trailing)
        }
        .lineLimit(1)
    }
}

/// A small table of usage groups (models, or the main thread and its sub-agents).
struct QuickPanelBoardGroups: View {
    let title: String
    let groups: [StatisticsGroup]
    let empty: String
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        QuickPanelFrameBox(title: title, trailing: groups.isEmpty ? "" : "\(groups.count)") {
            VStack(alignment: .leading, spacing: 6) {
                if groups.isEmpty || (groups.count == 1 && groups[0].label == "main" && title == "Threads") {
                    Text(empty).panelText(.callout).foregroundStyle(Ink.tertiary)
                } else {
                    columns(Text(""), ["Responses", "Tokens", "Cost"], heads: true)
                    ForEach(groups.prefix(8), id: \.label) { group in
                        columns(
                            Text(group.label).panelText(.callout).foregroundStyle(Ink.primary),
                            [
                                "\(group.totals.responses)",
                                QuickPanelAgentSessionRows.tokens(group.totals.tokens.total),
                                QuickPanelAgentSessionRows.cost(group.totals),
                            ])
                    }
                    if groups.count > 8 {
                        Text("+ \(groups.count - 8) more")
                            .panelText(.caption)
                            .foregroundStyle(Ink.tertiary)
                    }
                }
            }
        }
    }

    /// One row: the name, then responses, tokens and cost right-aligned in `.codeSmall` (secondary, primary,
    /// gold), or the column heads in tertiary `.caption`.
    private func columns(_ name: some View, _ values: [String], heads: Bool = false) -> some View {
        let columns: [(width: CGFloat, color: Color)] = [(64, Ink.secondary), (56, Ink.primary), (64, Ink.gold)]
        return HStack(spacing: 8) {
            name
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(zip(values, columns).enumerated()), id: \.offset) { _, column in
                Text(column.0)
                    .panelText(heads ? .caption : .codeSmall)
                    .foregroundStyle(heads ? Ink.tertiary : column.1.color)
                    .frame(width: column.1.width, alignment: .trailing)
            }
        }
        .lineLimit(1)
    }
}

/// Identifiers, where it runs, how its state is known, its transcript, and the agent's rate limits.
struct QuickPanelBoardDetails: View {
    let data: QuickPanelSessionBoardData
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        QuickPanelFrameBox(title: "Details") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(QuickPanelBoardFormat.details(data).enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(QuickPanelBoardHeader.sentenceCase(item.0))
                            .panelText(.callout)
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                            .frame(width: 116, alignment: .leading)
                        Text(item.1)
                            .panelText(.codeSmall)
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
