import DailyCore
import SwiftUI

/// Today's Projects card: the Luuna runtime's projects by name, each a way into its board. Read
/// from `lu projects` through `LuunaStore`; a failed or missing read says so, never "no projects".
struct TodayProjectsSection: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore

    static let shownLimit = 5

    var body: some View {
        TodaySection("Projects") {
            TodayLink("Projects", accessibilityLabel: "Open Projects") { navigation.section = .projects }
        } content: {
            if let records = luuna.projects.value, !records.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    let shown = Array(Self.sorted(records).prefix(Self.shownLimit).enumerated())
                    ForEach(shown, id: \.element.id) { index, record in
                        if index > 0 { Hairline() }
                        TodayProjectRow(record: record) {
                            projects.selectLuuna(LuunaProjectBinding(origin: luuna.origin, projectID: record.id))
                            navigation.projectTab = .board
                            navigation.section = .projects
                        }
                    }
                }
                if records.count > Self.shownLimit {
                    Text("\(records.count - Self.shownLimit) more in Projects")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                // A failed refresh keeps the last list: say it is stale, and when it was read.
                if luuna.projects.isShowingRetainedValue {
                    LuunaObservedNote(name: "Projects", observation: luuna.projects, origin: luuna.origin)
                }
            } else if luuna.projects.value != nil, luuna.projects.state.isSuccess {
                quiet("The runtime has no registered project.")
            } else {
                quiet(LuunaStatusWords.connection(luuna).text)
            }
        }
        .task {
            if luuna.projects.value == nil, !luuna.isRefreshing { await luuna.refresh() }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .padding(.vertical, Space.s1)
    }

    static func sorted(_ records: [LuunaProjectRecord]) -> [LuunaProjectRecord] {
        records.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct TodayProjectRow: View {
    let record: LuunaProjectRecord
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2) {
                ProjectSwatch(id: record.id)
                Text(verbatim: record.name)
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: Space.s2)
                Image(systemName: "arrow.up.right")
                    .iconRole(.caption)
                    .foregroundStyle(hovered ? Theme.ink : Theme.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.s2)
            .padding(.vertical, Space.s2Half)
            .surface(hovered ? Theme.softFill : .clear, radius: Radius.md)
            .padding(.horizontal, -Space.s2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help("Open the \(record.name) board")
        .accessibilityLabel("Open the \(record.name) board")
    }
}

/// A project's own colour as a small outlined square (the same wash everywhere the project appears).
struct ProjectSwatch: View {
    let id: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        shape.fill(Wash.stable(for: id).color)
            .overlay(shape.strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth))
            .frame(width: Metrics.markSize + Space.s1, height: Metrics.markSize + Space.s1)
            .accessibilityHidden(true)
    }
}
