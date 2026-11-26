import AgentSessionsCore
import SwiftUI

/// One agent session's board: live state, where it runs, and every statistic its logs give — tokens by
/// class and model, cost, context fill, cache hit rate, activity over time, sub-agents, rate limits.
/// Opened with Return on a session row; the action list under it uses the panel's usual keys.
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
                message("Statistics unavailable: \(QuickPanelBoardFormat.describe(error))")
            case .success(let data):
                ScrollView { board(data) }
            }
        }
        .panelFont(11.5)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent session statistics")
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).foregroundStyle(Ink.meta)
            table
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func board(_ data: QuickPanelSessionBoardData) -> some View {
        let statistics = data.statistics
        return VStack(alignment: .leading, spacing: 12) {
            QuickPanelBoardHeader(data: data)
            QuickPanelBoardTiles(statistics: statistics, now: data.takenMs)
            HStack(alignment: .top, spacing: 12) {
                activity(statistics).frame(maxWidth: .infinity)
                QuickPanelBoardTokenMix(statistics: statistics).frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: 12) {
                QuickPanelBoardGroups(title: "models", groups: statistics.byModel, empty: "No responses yet")
                    .frame(maxWidth: .infinity)
                QuickPanelBoardGroups(
                    title: "threads", groups: statistics.byThread, empty: "Main conversation only"
                )
                .frame(maxWidth: .infinity)
            }
            QuickPanelBoardDetails(data: data)
            QuickPanelMonitorBox(title: "actions") { table.frame(minHeight: 150) }
        }
        .padding(.trailing, 6)
    }

    private func activity(_ statistics: SessionStatistics) -> some View {
        let values = statistics.timeline.map { Double($0.tokens) }
        let peak = values.max() ?? 0
        return QuickPanelMonitorBox(
            title: "activity",
            trailing: "per \(QuickPanelBoardFormat.duration(statistics.bucketMs)) · peak "
                + QuickPanelAgentSessionRows.tokens(Int64(peak))
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if values.isEmpty {
                    Text("No responses yet").foregroundStyle(Ink.meta)
                } else {
                    QuickPanelSparkGraph(values: values, maximum: peak, length: max(values.count, 2))
                        .frame(height: 88)
                    HStack {
                        Text(QuickPanelBoardFormat.clock(statistics.firstMs)).foregroundStyle(Ink.meta)
                        Spacer(minLength: 0)
                        Text("\(statistics.totals.responses) responses").foregroundStyle(Ink.meta)
                        Spacer(minLength: 0)
                        Text(QuickPanelBoardFormat.clock(statistics.lastMs)).foregroundStyle(Ink.meta)
                    }
                }
            }
        }
    }
}

/// Title line: agent, name, live state, where it runs, model and folder.
struct QuickPanelBoardHeader: View {
    let data: QuickPanelSessionBoardData
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        let session = data.session
        let name =
            session.title ?? session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? session.sessionID
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(session.agent.label) · \(name)").panelFont(17, weight: .semibold).foregroundStyle(Ink.title)
                    .lineLimit(1)
                Text("● \(QuickPanelAgentSessionRows.badge(session))")
                    .foregroundStyle(QuickPanelBoardFormat.color(session.state))
                Spacer(minLength: 0)
                Text(QuickPanelAgentSessionRows.surfaceLabel(session)).foregroundStyle(Ink.cyan)
            }
            Text(
                [
                    session.model ?? data.stored?.model, session.origin,
                    session.cwd.map { QuickPanelBoardFormat.home($0) },
                ].compactMap { $0 }.joined(separator: " · ")
            )
            .foregroundStyle(Ink.meta).lineLimit(1).truncationMode(.middle)
        }
    }
}
