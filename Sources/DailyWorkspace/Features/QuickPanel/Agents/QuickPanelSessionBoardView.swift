import AgentSessionsCore
import SwiftUI

/// One agent session's board: live state, where it runs, and every statistic its logs give — tokens by
/// class and model, cost, context fill, cache hit rate, activity over time, sub-agents, rate limits.
/// Opened with Return on a session row; the action list under it uses the panel's usual keys. The top bar
/// already names the session, so the board starts with its status tags.
@MainActor
struct QuickPanelSessionBoardView<Table: View>: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var sessions: QuickPanelAgentSessions
    @ViewBuilder let table: Table
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        Group {
            switch sessions.board {
            case nil:
                message("Reading this session's statistics…")
            case .failure(let error):
                message("Statistics unavailable: \(QuickPanelBoardFormat.describe(error))", isError: true)
            case .success(let data):
                ScrollView { board(data) }
            }
        }
        .panelText(.callout)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent session statistics")
    }

    /// The action rows at their full height (a section label and one row each), so they don't scroll inside the board.
    private var tableHeight: CGFloat {
        PascalMetrics.sectionHeight + CGFloat(max(1, controller.rows.count)) * PascalMetrics.rowHeight + 16
    }

    private func message(_ text: String, isError: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            Text(text)
                .panelText(.subtitle)
                .foregroundStyle(isError ? Ink.coral : Ink.secondary)
            table
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func board(_ data: QuickPanelSessionBoardData) -> some View {
        let statistics = data.statistics
        return VStack(alignment: .leading, spacing: PascalMetrics.edgeInset) {
            QuickPanelBoardHeader(data: data)
                .padding(.bottom, 2)
            QuickPanelBoardTiles(statistics: statistics, now: data.takenMs)
            QuickPanelTileGrid(minimum: 320) {
                activity(statistics)
                QuickPanelBoardTokenMix(statistics: statistics)
                QuickPanelBoardGroups(title: "Models", groups: statistics.byModel, empty: "No responses yet")
                QuickPanelBoardGroups(title: "Threads", groups: statistics.byThread, empty: "Main conversation only")
            }
            QuickPanelBoardDetails(data: data)
            table.frame(minHeight: min(tableHeight, 320))
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func activity(_ statistics: SessionStatistics) -> some View {
        let values = statistics.timeline.map { Double($0.tokens) }
        let peak = values.max() ?? 0
        return QuickPanelFrameBox(
            title: "Activity",
            trailing: "per \(QuickPanelBoardFormat.duration(statistics.bucketMs)) · peak "
                + QuickPanelAgentSessionRows.tokens(Int64(peak))
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if values.isEmpty {
                    Text("No responses yet").panelText(.callout).foregroundStyle(Ink.tertiary)
                } else {
                    QuickPanelSparkGraph(values: values, maximum: peak, length: max(values.count, 2))
                        .frame(height: 80)
                        .accessibilityLabel("Tokens per interval")
                    HStack {
                        Text(QuickPanelBoardFormat.clock(statistics.firstMs))
                        Spacer(minLength: 0)
                        Text("\(statistics.totals.responses) responses")
                        Spacer(minLength: 0)
                        Text(QuickPanelBoardFormat.clock(statistics.lastMs))
                    }
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
                    .lineLimit(1)
                }
            }
        }
    }
}

/// Status line under the top bar's title: the live state as a signal tag, where it runs, then model, origin
/// and folder. The session's name is not repeated here; the top bar shows it.
struct QuickPanelBoardHeader: View {
    let data: QuickPanelSessionBoardData
    private typealias Ink = QuickPanelPascalSkin.Ink

    /// "state from" → "State from": labels and tags read in sentence case.
    static func sentenceCase(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The state's tag: its signal colour on the soft ground; states without a signal use the neutral tag.
    static func tag(_ state: LiveState) -> (tint: Color, ground: Color) {
        switch state {
        case .attention: (Ink.coral, Ink.coralSoft)
        case .running: (Ink.cyan, Ink.cyanSoft)
        case .stale: (Ink.gold, Ink.goldSoft)
        default: (Ink.secondary, Ink.header)
        }
    }

    var body: some View {
        let session = data.session
        let surfaceText = QuickPanelAgentSessionRows.surfaceLabel(session)
        let meta = [
            session.model ?? data.stored?.model, session.origin, session.cwd.map { QuickPanelBoardFormat.home($0) },
        ].compactMap { $0 }.joined(separator: " · ")

        let tag = Self.tag(session.state)

        HStack(spacing: 8) {
            QuickPanelBadgePill(
                text: Self.sentenceCase(QuickPanelAgentSessionRows.badge(session)), tint: tag.tint,
                background: tag.ground)
            if !surfaceText.isEmpty {
                QuickPanelBadgePill(text: surfaceText)
            }
            Text(meta)
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
