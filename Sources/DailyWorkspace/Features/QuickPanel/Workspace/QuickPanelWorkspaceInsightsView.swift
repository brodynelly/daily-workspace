import SwiftUI

/// The dashboard above a workspace's launch rows: a two-by-two grid of frosted cards (branch and
/// changes, then activity and agents), then one frosted card that stacks the details one field per row.
@MainActor
struct QuickPanelWorkspaceInsightsView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var insights: QuickPanelWorkspaceInsights
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let report = insights.report {
                if report.isRepository {
                    repository(report)
                } else {
                    Text("\(report.error ?? "No Git data") · \(controller.shortPath(report.path))")
                        .panelFont(12.5)
                        .foregroundStyle(Ink.meta)
                }
                details(report)
            } else {
                Text(insights.loading ? "Reading workspace…" : "")
                    .panelFont(12.5)
                    .foregroundStyle(Ink.meta)
            }
        }
        .panelFont(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace details")
    }

    // MARK: Status grid

    private func repository(_ report: QuickPanelWorkspaceReport) -> some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                branch(report)
                changes(report)
            }
            GridRow {
                activity(report)
                agents(report)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func branch(_ report: QuickPanelWorkspaceReport) -> some View {
        let stashes = report.stashes > 0 ? "\(report.stashes) \(report.stashes == 1 ? "stash" : "stashes")" : ""
        return QuickPanelMonitorBox(title: "branch", trailing: stashes, fill: true) {
            VStack(alignment: .leading, spacing: 5) {
                Text(report.branch)
                    .panelFont(13.5, weight: .semibold)
                    .foregroundStyle(Ink.title)
                    .lineLimit(1)
                if report.upstream.isEmpty {
                    Text("no upstream").panelFont(11.5).foregroundStyle(Ink.meta)
                } else {
                    HStack(spacing: 10) {
                        Text("↑\(report.ahead) ↓\(report.behind)")
                            .panelMonoFont(11)
                            .foregroundStyle(report.ahead + report.behind > 0 ? Ink.gold : Ink.meta)
                        Text(report.upstream)
                            .panelFont(11.5)
                            .foregroundStyle(Ink.meta)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private func changes(_ report: QuickPanelWorkspaceReport) -> some View {
        let dirty = report.staged + report.modified + report.untracked + report.conflicts
        return QuickPanelMonitorBox(title: "changes", fill: true) {
            VStack(alignment: .leading, spacing: 5) {
                Text(dirty == 0 ? "clean" : "\(report.staged) staged · \(report.modified) modified")
                    .panelFont(13, weight: .medium)
                    .foregroundStyle(dirty == 0 ? Ink.cyan : Ink.primary)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    Text("\(report.untracked) untracked")
                        .panelFont(11.5)
                        .foregroundStyle(Ink.meta)
                    if report.conflicts > 0 {
                        Text("\(report.conflicts) conflicts")
                            .panelFont(11.5, weight: .medium)
                            .foregroundStyle(Ink.coral)
                    }
                    Text("+\(report.uncommittedAdded) −\(report.uncommittedRemoved)")
                        .panelMonoFont(11)
                        .foregroundStyle(Ink.meta)
                }
                .lineLimit(1)
            }
        }
    }

    private func activity(_ report: QuickPanelWorkspaceReport) -> some View {
        QuickPanelMonitorBox(title: "14 days", trailing: "\(report.commits7Days) this week", fill: true) {
            VStack(alignment: .leading, spacing: 5) {
                QuickPanelSparkGraph(
                    values: report.dailyCommits.map(Double.init),
                    maximum: Double(max(1, report.dailyCommits.max() ?? 1)), length: 14
                )
                .frame(height: 22)
                Text("+\(report.added7Days) −\(report.removed7Days) lines this week")
                    .panelMonoFont(11)
                    .foregroundStyle(Ink.meta)
                    .lineLimit(1)
            }
        }
    }

    private func agents(_ report: QuickPanelWorkspaceReport) -> some View {
        let share = report.commits30Days == 0 ? 0 : report.agentCommits30Days * 100 / report.commits30Days
        return QuickPanelMonitorBox(title: "agents", trailing: "30 days", fill: true) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text("\(report.agentCommits30Days)/\(report.commits30Days) co-authored")
                        .panelFont(12)
                        .foregroundStyle(Ink.primary)
                    Spacer(minLength: 0)
                    Text("\(share)%")
                        .panelMonoFont(11)
                        .foregroundStyle(Ink.meta)
                }
                .lineLimit(1)
                QuickPanelMeter(fraction: Double(share) / 100, inverted: true).frame(height: 6)
                Text("agent-assisted commits")
                    .panelFont(11.5)
                    .foregroundStyle(Ink.meta)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Details

    private func details(_ report: QuickPanelWorkspaceReport) -> some View {
        let running = controller.agentsRunning(in: report.path)
        return QuickPanelMonitorBox(title: "details") {
            VStack(alignment: .leading, spacing: 8) {
                if !report.lastCommitHash.isEmpty {
                    field("last commit") {
                        if let subject = report.lastCommitSubject, !subject.isEmpty {
                            Text(subject).panelFont(12).foregroundStyle(Ink.primary).lineLimit(1).truncationMode(.tail)
                        }
                        Text("\(report.lastCommitHash) · \(report.lastCommitAge)")
                            .panelMonoFont(11)
                            .foregroundStyle(Ink.meta)
                    }
                }
                field("running") {
                    if running.isEmpty {
                        Text("no agent sessions here").panelFont(12).foregroundStyle(Ink.meta)
                    } else {
                        ForEach(running, id: \.id) { agent in
                            HStack(spacing: 8) {
                                QuickPanelStatusDot(status: agent.status)
                                Text(agent.title).panelFont(12).foregroundStyle(Ink.primary).lineLimit(1)
                                Text(agent.status.isEmpty ? "unknown" : agent.status)
                                    .panelFont(11.5)
                                    .foregroundStyle(Ink.meta)
                            }
                        }
                    }
                }
                if !report.stack.isEmpty {
                    field("stack") {
                        Text(report.stack.joined(separator: " · "))
                            .panelFont(12)
                            .foregroundStyle(Ink.primary)
                            .lineLimit(1)
                    }
                }
                if let files = report.topFiles, !files.isEmpty {
                    field("hot files") { hotFiles(files) }
                }
            }
        }
    }

    /// "name ×count" entries, with the name bright and the count dimmed so each file reads as one unit.
    private func hotFiles(_ files: [String]) -> some View {
        HStack(spacing: 14) {
            ForEach(files, id: \.self) { entry in
                let split = entry.range(of: " ×", options: .backwards)
                HStack(spacing: 3) {
                    Text(split.map { String(entry[..<$0.lowerBound]) } ?? entry)
                        .panelMonoFont(11)
                        .foregroundStyle(Ink.primary)
                    if let split {
                        Text("×\(entry[split.upperBound...])")
                            .panelMonoFont(10.5)
                            .foregroundStyle(Ink.meta)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .clipped()
    }

    private func field<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).panelFont(11.5, weight: .medium).foregroundStyle(Ink.cyan).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { value() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
