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

/// One due item, laid out as its row on Open Loops: a checkbox where its owner accepts completion here (local
/// tasks), the title with when it is due under it ("Due Nov 24 · overdue", the same date line), then the owner's
/// name and its native status (quiet). One row anatomy on both screens, so a due item reads the same wherever it is.
private struct DueRow: View {
    @EnvironmentObject private var openLoops: OpenLoopsStore
    @EnvironmentObject private var tasks: TaskStore
    @State private var checkboxHovered = false

    let item: TodayDueItem
    let day: LocalDay

    private var loop: OpenLoop { item.loop }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            checkbox
                .frame(width: OpenLoopRow.leadingColumn)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: loop.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(loop.isDoneInSource ? Theme.inkMuted : Theme.ink)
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
        }
        .padding(.vertical, Space.s2Half)
        .accessibilityElement(children: .contain)
    }

    /// Complete or reopen a local task through `TaskStore`. Reminders keep an empty column here: they are completed
    /// on Open Loops, which asks first because the write goes to Apple Reminders.
    @ViewBuilder private var checkbox: some View {
        if loop.authority == .local, let task = openLoops.task(for: loop) {
            let label = task.isCompleted ? "Reopen \(loop.title)" : "Complete \(loop.title)"
            Button {
                tasks.toggle(task)
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .iconRole(.control)
                    .foregroundStyle(task.isCompleted ? Theme.inkMuted : (checkboxHovered ? Theme.ink : Theme.inkBody))
                    .frame(width: Metrics.controlSm, height: Metrics.controlSm)
                    .background(Circle().fill(checkboxHovered ? Theme.softFill : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { checkboxHovered = $0 }
            .help(label)
            .accessibilityLabel(label)
        } else {
            Color.clear.frame(height: 1)
        }
    }
}
