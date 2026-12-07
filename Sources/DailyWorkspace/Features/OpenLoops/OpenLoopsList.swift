import DailyCore
import SwiftUI

/// The Open Loops list: "Needs you" first, split by when it is due (`NeedsYouGroup`: overdue, today, upcoming, no
/// date), then other and done items. A native list, so rows select, hover and take the keyboard: Space completes or
/// reopens the selected local task, Return or a double-click edits a local task, and Delete asks to delete a local
/// task. Space on a reminder asks before completing it, never completes it on its own: that writes to Apple
/// Reminders and cannot be undone here. Every write goes through `actions` to the owner's own store.
struct OpenLoopsList: View {
    let sections: OpenLoopsSections
    let today: LocalDay
    /// What an empty "Needs you" says: never "nothing" while a source could not be read.
    let nothingNeedsYou: String
    let actions: OpenLoopRowActions
    /// The listed item with this id, or nil.
    let lookUp: (String) -> OpenLoop?
    @Binding var selection: String?

    /// A row's leading column and the gap after it: where a bucket label starts, so it sits over the titles.
    static let groupIndent = OpenLoopRow.leadingColumn + Space.s2

    var body: some View {
        List(selection: $selection) {
            Section {
                if sections.needsYou.isEmpty {
                    Text(nothingNeedsYou)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .selectionDisabled()
                }
                ForEach(NeedsYouGroup.groups(sections.needsYou, today: today)) { group in
                    BucketLabel(group: group)
                    ForEach(group.loops) { row($0) }
                }
            } header: {
                SectionLabel("Needs you", count: "\(sections.needsYou.count)")
            }
            if !sections.other.isEmpty {
                Section {
                    ForEach(sections.other) { row($0) }
                } header: {
                    SectionLabel("Other", count: "\(sections.other.count)").padding(.top, Space.s3)
                }
            }
            if !sections.done.isEmpty {
                Section {
                    ForEach(sections.done) { row($0) }
                } header: {
                    SectionLabel("Done", count: "\(sections.done.count)").padding(.top, Space.s3)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            if let loop = ids.first.flatMap(lookUp) { menu(for: loop) }
        } primaryAction: { ids in
            if let id = ids.first { primaryAction(id) }
        }
        .onDeleteCommand { askToDeleteSelection() }
        .onKeyPress(.space) { pressSpace() ? .handled : .ignored }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Open loops")
    }

    private func row(_ loop: OpenLoop) -> some View {
        OpenLoopRow(loop: loop, today: today, actions: actions).tag(loop.id)
    }

    // MARK: Triage

    @ViewBuilder private func menu(for loop: OpenLoop) -> some View {
        let owner = loop.ownerActions
        if owner.contains(.complete) { Button("Complete") { actions.toggle(loop) } }
        if owner.contains(.reopen) { Button("Reopen") { actions.toggle(loop) } }
        if owner.contains(.completeReminder) { Button("Complete in Reminders") { actions.toggle(loop) } }
        if owner.contains(.edit) { Button("Edit…") { actions.edit(loop) } }
        if loop.authority == .local, let note = loop.sourcePath {
            Button("Open linked note") { actions.openNote(note) }
        }
        if owner.contains(.delete) {
            Divider()
            Button("Delete…", role: .destructive) { actions.delete(loop) }
        }
    }

    /// Return or a double-click: edit a local task.
    private func primaryAction(_ id: String) {
        if let loop = lookUp(id), loop.ownerActions.contains(.edit) { actions.edit(loop) }
    }

    /// What Space does to the selected row.
    enum SpaceAction: Equatable {
        /// Complete or reopen a local task in `tasks.json` (it toggles back).
        case toggleTask
        /// Ask first, then complete a reminder in Apple Reminders.
        case confirmReminder
    }

    /// Space completes or reopens a local task. A reminder is never completed by
    /// the key alone: completing writes to Apple Reminders, the reminder then leaves the list, and the app has no
    /// reopen for it, so Space asks first. Its checkbox and "Complete in Reminders" stay as they were.
    static func spaceAction(for loop: OpenLoop?, id: String) -> SpaceAction? {
        guard let loop else { return nil }
        if loop.ownerActions.contains(.complete) || loop.ownerActions.contains(.reopen) { return .toggleTask }
        return loop.ownerActions.contains(.completeReminder) ? .confirmReminder : nil
    }

    private func pressSpace() -> Bool {
        guard let id = selection else { return false }
        let loop = lookUp(id)
        switch Self.spaceAction(for: loop, id: id) {
        case .toggleTask?:
            if let loop { actions.toggle(loop) }
            return true
        case .confirmReminder?:
            if let loop { actions.confirmCompleteReminder(loop) }
            return true
        case nil:
            return false
        }
    }

    private func askToDeleteSelection() {
        guard let loop = selection.flatMap(lookUp), loop.ownerActions.contains(.delete) else { return }
        actions.delete(loop)
    }
}

/// A list section's title with its count after it.
private struct SectionLabel: View {
    let title: String
    let count: String

    init(_ title: String, count: String) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.s2) {
            Text(title)
                .textRole(.overline, lineBox: false)
                .foregroundStyle(Theme.inkBody)
            Text(verbatim: count)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .monospacedDigit()
                .padding(.horizontal, Space.s1Half)
                .padding(.vertical, Space.sHalf)
                .background(Capsule(style: .continuous).fill(Theme.softFill))
        }
        .padding(.vertical, Space.sHalf)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The label over one "Needs you" bucket ("Overdue 1", "Today 2"): a quiet, unselectable line in the list, so the
/// arrow keys move between items and skip it. VoiceOver reads it as a heading.
private struct BucketLabel: View {
    let group: NeedsYouGroup

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
            Text(group.bucket.title)
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.inkMuted)
            Text(verbatim: "\(group.loops.count)")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .monospacedDigit()
        }
        .padding(.top, Space.s2)
        .padding(.leading, OpenLoopsList.groupIndent)
        .selectionDisabled()
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
