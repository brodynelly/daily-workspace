import DailyCore
import SwiftUI

/// "Due today": overdue items first, then items whose own date is today, as hairline rows. Local tasks complete
/// through `TaskStore`; project issues and plans belong to Luuna/Missions. A source that could not be read is said
/// above the rows, so "nothing due" never hides it.
struct TodayDueSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var openLoops: OpenLoopsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let day: LocalDay

    var body: some View {
        let items = TodayDue.items(from: openLoops, on: day)
        let notices = TodayDue.notices(from: openLoops)
        TodaySection("Due today") {
            TodayLink("Open Loops", accessibilityLabel: "Show every open loop") {
                model.navigation.section = .openLoops
            }
        } content: {
            if !notices.isEmpty {
                Callout(tone: .attention) { ForEach(notices, id: \.self) { Text($0) } }
                    .accessibilityLabel("Some sources could not be read")
            }
            if items.isEmpty {
                Text(emptyText)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.vertical, Space.s2)
            } else {
                TodayRows(items) { DueRow(item: $0, day: day) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Due today")
                    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: items.map(\.id))
            }
        }
    }

    private var emptyText: String {
        if openLoops.isRefreshing && openLoops.loops.isEmpty { return "Reading your sources…" }
        let readable = TodayDue.datedAuthorities.filter { openLoops.observations[$0]?.state.isReadable == true }
        if readable == [.local] { return "No local tasks are due today." }
        if readable == [.reminders] { return "No reminders are due today." }
        return readable.isEmpty ? "No dated sources are available." : "Nothing is due today."
    }
}

/// One due item, laid out as its row on Open Loops: the title with when it is due under it ("Due Nov 24 ·
/// overdue", the same date line), then the owner's name, its native status (quiet) and the one action its owner
/// allows here.
private struct DueRow: View {
    @EnvironmentObject private var openLoops: OpenLoopsStore
    @EnvironmentObject private var tasks: TaskStore

    let item: TodayDueItem
    let day: LocalDay

    private var loop: OpenLoop { item.loop }

    /// Wide enough for "Complete" or "Reopen" in the small control size, so every row's badge lines up.
    private static let actionColumn: CGFloat = 76

    var body: some View {
        HStack(alignment: .center, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: loop.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                let meta = TodayDue.meta(item, on: day)
                if !meta.isEmpty { meta.textRole(.bodySmall, lineBox: false) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(TodayDue.sourceName(loop.authority))
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize()
            StatusBadge(loop.nativeStatus, tone: TodayDue.tone(for: loop))
            action.frame(width: Self.actionColumn, alignment: .trailing)
        }
        .padding(.vertical, Space.s2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var action: some View {
        switch loop.authority {
        case .local:
            if let task = openLoops.task(for: loop) {
                Button(task.isCompleted ? "Reopen" : "Complete") { tasks.toggle(task) }
                    .buttonStyle(.secondary)
                    .controlSize(.small)
                    .accessibilityLabel(task.isCompleted ? "Reopen \(loop.title)" : "Complete \(loop.title)")
            }
        case .reminders, .luuna, .mail:
            Color.clear.frame(height: 0)
        }
    }
}
