import SwiftUI

/// The dashboard above a workspace's launch rows: the branch line, four adaptive stat tiles (changes, upstream,
/// commits this week, co-authored share), then one card of details laid out in two columns when there is room.
@MainActor
struct QuickPanelWorkspaceInsightsView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var insights: QuickPanelWorkspaceInsights
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            if let report = insights.report {
                if report.isRepository {
                    branch(report)
                    QuickPanelTileGrid(minimum: 140) {
                        changes(report)
                        upstream(report)
                        activity(report)
                        agents(report)
                    }
                } else {
                    Text("\(report.error ?? "No Git data") · \(controller.shortPath(report.path))")
                        .panelText(.subtitle)
                        .foregroundStyle(Ink.secondary)
                }
                details(report)
            } else {
                Text(insights.loading ? "Reading workspace…" : "")
                    .panelText(.subtitle)
                    .foregroundStyle(Ink.secondary)
            }
        }
        .panelText(.callout)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace details")
    }

    // MARK: Status

    private func branch(_ report: QuickPanelWorkspaceReport) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .panelIcon(.small)
                .foregroundStyle(Ink.secondary)
            Text(report.branch)
                .panelText(.headline)
                .foregroundStyle(Ink.title)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text(report.upstream.isEmpty ? "No upstream" : "→ \(report.upstream)")
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
                .truncationMode(.middle)
            if report.stashes > 0 {
                QuickPanelBadgePill(text: "\(report.stashes) \(report.stashes == 1 ? "stash" : "stashes")")
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func changes(_ report: QuickPanelWorkspaceReport) -> some View {
        let dirty = report.staged + report.modified + report.untracked + report.conflicts
        var parts = ["\(report.staged) staged", "\(report.modified) modified", "\(report.untracked) untracked"]
        if report.conflicts > 0 { parts.insert("\(report.conflicts) conflicts", at: 0) }
        return QuickPanelStatTile(
            label: "Changes", value: "\(dirty)",
            note: dirty == 0 ? "Working tree clean" : parts.joined(separator: " · "),
            tint: report.conflicts > 0 ? Ink.coral : Ink.title
        ) {
            if dirty > 0 {
                Text("+\(report.uncommittedAdded) −\(report.uncommittedRemoved) lines")
                    .panelText(.codeSmall)
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func upstream(_ report: QuickPanelWorkspaceReport) -> some View {
        let drift = report.ahead + report.behind
        return QuickPanelStatTile(
            label: "Upstream", value: report.upstream.isEmpty ? "—" : "↑\(report.ahead) ↓\(report.behind)",
            note: report.upstream.isEmpty
                ? "No upstream branch"
                : drift == 0 ? "In sync" : "\(report.ahead) to push · \(report.behind) to pull",
            tint: drift > 0 ? Ink.gold : Ink.title)
    }

    private func activity(_ report: QuickPanelWorkspaceReport) -> some View {
        QuickPanelStatTile(
            label: "Commits", value: "\(report.commits7Days)", unit: "this week",
            note: "+\(report.added7Days) −\(report.removed7Days) lines"
        ) {
            QuickPanelSparkGraph(
                values: report.dailyCommits.map(Double.init),
                maximum: Double(max(1, report.dailyCommits.max() ?? 1)), length: 14
            )
            .frame(height: 20)
            .accessibilityLabel("Commits per day, last 14 days")
        }
    }

    private func agents(_ report: QuickPanelWorkspaceReport) -> some View {
        let share = report.commits30Days == 0 ? 0 : report.agentCommits30Days * 100 / report.commits30Days
        return QuickPanelStatTile(
            label: "Co-authored", value: "\(share)%",
            note: "\(report.agentCommits30Days) of \(report.commits30Days) commits by agents · 30 days"
        ) {
            QuickPanelMeter(fraction: Double(share) / 100, inverted: true).frame(height: 4)
        }
    }

    // MARK: Details

    private func details(_ report: QuickPanelWorkspaceReport) -> some View {
        let running = controller.agentsRunning(in: report.path)
        return QuickPanelFrameBox(title: "Details") {
            QuickPanelTileGrid(minimum: 320, spacing: 8) {
                if !report.lastCommitHash.isEmpty {
                    field("Last commit") {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if let subject = report.lastCommitSubject, !subject.isEmpty {
                                Text(subject).panelText(.callout).foregroundStyle(Ink.primary).truncationMode(.tail)
                            }
                            Text("\(report.lastCommitHash) · \(report.lastCommitAge)")
                                .panelText(.codeSmall)
                                .foregroundStyle(Ink.tertiary)
                                .fixedSize()
                        }
                    }
                }
                field("Running") {
                    if running.isEmpty {
                        Text("No agent sessions here").panelText(.callout).foregroundStyle(Ink.tertiary)
                    } else {
                        ForEach(running, id: \.id) { agent in
                            HStack(spacing: 8) {
                                QuickPanelStatusDot(status: agent.status)
                                Text(agent.title).panelText(.callout).foregroundStyle(Ink.primary)
                                Text(agent.status.isEmpty ? "unknown" : agent.status)
                                    .panelText(.caption)
                                    .foregroundStyle(Ink.secondary)
                            }
                        }
                    }
                }
                if !report.stack.isEmpty {
                    field("Stack") {
                        Text(report.stack.joined(separator: " · ")).panelText(.callout).foregroundStyle(Ink.primary)
                    }
                }
                if let files = report.topFiles, !files.isEmpty {
                    field("Hot files") { hotFiles(files) }
                }
            }
        }
    }

    /// "name ×count" entries, with the name bright and the count dimmed so each file reads as one unit. Only as
    /// many whole entries as fit are shown; a file name is never cut at the card's edge.
    private func hotFiles(_ files: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach((1...max(1, files.count)).reversed(), id: \.self) { count in
                HStack(spacing: 12) {
                    ForEach(files.prefix(count), id: \.self) { entry in hotFile(entry) }
                }
            }
        }
    }

    private func hotFile(_ entry: String) -> some View {
        let split = entry.range(of: " ×", options: .backwards)
        return HStack(spacing: 3) {
            Text(split.map { String(entry[..<$0.lowerBound]) } ?? entry)
                .foregroundStyle(Ink.primary)
            if let split {
                Text("×\(entry[split.upperBound...])")
                    .foregroundStyle(Ink.tertiary)
            }
        }
        .panelText(.codeSmall)
        .fixedSize()
    }

    /// A key–value row: the label in `.callout` secondary, the value beside it on the same baseline.
    private func field<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name)
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
                .frame(width: 76, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) { value() }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }
}
