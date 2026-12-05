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
                message("Statistics unavailable: \(QuickPanelBoardFormat.describe(error))", isError: true)
            case .success(let data):
                ScrollView { board(data) }
            }
        }
        .panelFont(12)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent session statistics")
    }

    private func message(_ text: String, isError: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text)
                .panelFont(13)
                .foregroundStyle(isError ? Ink.coral : Ink.meta)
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
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                QuickPanelBoardGroups(title: "models", groups: statistics.byModel, empty: "No responses yet")
                    .frame(maxWidth: .infinity)
                QuickPanelBoardGroups(
                    title: "threads", groups: statistics.byThread, empty: "Main conversation only"
                )
                .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            QuickPanelBoardDetails(data: data)
            QuickPanelMonitorBox(title: "actions") { table.frame(minHeight: 168) }
        }
        .padding(.trailing, 4)
    }

    private func activity(_ statistics: SessionStatistics) -> some View {
        let values = statistics.timeline.map { Double($0.tokens) }
        let peak = values.max() ?? 0
        return QuickPanelMonitorBox(
            title: "activity",
            trailing: "per \(QuickPanelBoardFormat.duration(statistics.bucketMs)) · peak "
                + QuickPanelAgentSessionRows.tokens(Int64(peak)),
            fill: true
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if values.isEmpty {
                    Text("No responses yet").panelFont(12).foregroundStyle(Ink.empty)
                } else {
                    QuickPanelSparkGraph(values: values, maximum: peak, length: max(values.count, 2))
                        .frame(height: 88)
                    HStack {
                        Text(QuickPanelBoardFormat.clock(statistics.firstMs))
                            .panelMonoFont(10.5)
                            .foregroundStyle(Ink.meta)
                        Spacer(minLength: 0)
                        Text("\(statistics.totals.responses) responses")
                            .panelFont(11)
                            .foregroundStyle(Ink.meta)
                        Spacer(minLength: 0)
                        Text(QuickPanelBoardFormat.clock(statistics.lastMs))
                            .panelMonoFont(10.5)
                            .foregroundStyle(Ink.meta)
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
        let stateText = QuickPanelAgentSessionRows.badge(session)
        let surfaceText = QuickPanelAgentSessionRows.surfaceLabel(session)

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                QuickPanelStatusDot(status: session.state.rawValue)
                Text("\(session.agent.label) · \(name)")
                    .panelFont(16, weight: .semibold)
                    .foregroundStyle(Ink.title)
                    .lineLimit(1)
                    .layoutPriority(-1)
                QuickPanelBadgePill(
                    text: stateText,
                    tint: QuickPanelBoardFormat.color(session.state),
                    background: QuickPanelBoardFormat.color(session.state).opacity(0.14)
                )
                Spacer(minLength: 0)
                if !surfaceText.isEmpty {
                    QuickPanelBadgePill(text: surfaceText, tint: Ink.cyan)
                        .fixedSize()
                }
            }
            Text(
                [
                    session.model ?? data.stored?.model, session.origin,
                    session.cwd.map { QuickPanelBoardFormat.home($0) },
                ].compactMap { $0 }.joined(separator: " · ")
            )
            .panelFont(12)
            .foregroundStyle(Ink.context)
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }
}
