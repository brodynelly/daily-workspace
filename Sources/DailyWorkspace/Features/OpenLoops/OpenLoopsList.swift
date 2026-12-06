import DailyCore
import SwiftUI

/// The Open Loops list: "Needs you" first, split by when it is due (`NeedsYouGroup`: overdue, today, upcoming, no
/// date, flagged mail), then unread mail folded by subject (each group collapsed with its count),
/// then other and done items. A native list, so rows select, hover and take the keyboard: Space completes or reopens
/// the selected local task (or opens a mail group), Return or a double-click edits a local task (or opens a group),
/// and Delete asks to delete a local task. Space on a reminder asks before completing it, never completes it on its
/// own: that writes to Apple Reminders and cannot be undone here. Every write goes through `actions` to the
/// owner's own store.
struct OpenLoopsList: View {
    let sections: OpenLoopsSections
    let today: LocalDay
    /// Mail's read stopped at its cap and the filter shows Mail, so Mail counts are lower bounds ("95+").
    let mailCapped: Bool
    /// What an empty "Needs you" says: never "nothing" while a source could not be read.
    let nothingNeedsYou: String
    let actions: OpenLoopRowActions
    /// The listed item with this id, or nil (a mail group's row).
    let lookUp: (String) -> OpenLoop?
    @Binding var selection: String?
    @Binding var showsUnreadMail: Bool
    @Binding var expandedGroups: Set<String>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A mail group's leading column and the gap after it: where an expanded group's messages start, so their
    /// envelopes sit under the group's subject.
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
                    BucketLabel(group: group, mailCapped: mailCapped)
                    ForEach(group.loops) { row($0) }
                }
            } header: {
                SectionLabel("Needs you", count: count(sections.needsYou, flaggedMailListed: true))
            }
            if !sections.unreadMail.isEmpty { unreadMail }
            if !sections.other.isEmpty {
                Section {
                    ForEach(sections.other) { row($0) }
                } header: {
                    SectionLabel("Other", count: count(sections.other, flaggedMailListed: false)).padding(
                        .top, Space.s3)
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
        .onKeyPress(characters: CharacterSet(charactersIn: "erusUh")) { press in
            pressMailKey(press) ? .handled : .ignored
        }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Open loops")
    }

    /// Unread mail, each shared subject drawn as an ordinary row (the chevron in the column where checkboxes and
    /// envelopes sit), so rows keep one inset whether or not any group is listed. An expanded group's messages
    /// follow it, indented under its subject.
    private var unreadMail: some View {
        Section {
            if showsUnreadMail {
                ForEach(sections.unreadMail) { group in
                    if group.isSingle, let loop = group.loops.first {
                        row(loop)
                    } else {
                        MailGroupRow(group: group, expanded: expandedGroups.contains(group.id)) {
                            toggleGroup(group.id)
                        }
                        .tag(group.id)
                        if expandedGroups.contains(group.id) {
                            ForEach(group.loops) { row($0).padding(.leading, Self.groupIndent) }
                        }
                    }
                }
            }
        } header: {
            unreadMailHeader(count: sections.unreadMailCount).padding(.top, Space.s3)
        }
    }

    private func row(_ loop: OpenLoop) -> some View {
        OpenLoopRow(loop: loop, today: today, actions: actions).tag(loop.id)
    }

    /// A count, with "+" when Mail stopped at its cap and Mail items (or flagged mail beyond the cap) belong here.
    private func count(_ items: [OpenLoop], flaggedMailListed: Bool) -> String {
        let capped = mailCapped && (flaggedMailListed || items.contains { $0.authority.isMail })
        return "\(items.count)" + (capped ? "+" : "")
    }

    private func unreadMailHeader(count: Int) -> some View {
        Button {
            withAnimation(Motion.stateChange(reduceMotion: reduceMotion)) { showsUnreadMail.toggle() }
        } label: {
            HStack(spacing: Space.s1Half) {
                Image(systemName: "chevron.right")
                    .iconRole(.disclosure)
                    .rotationEffect(.degrees(showsUnreadMail ? 90 : 0))
                    .accessibilityHidden(true)
                SectionLabel("Unread mail", count: "\(count)" + (mailCapped ? "+" : ""))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(showsUnreadMail ? "Hide unread mail" : "Show unread mail")
        .accessibilityLabel("Unread mail, \(count)\(mailCapped ? " or more" : "") messages")
        .accessibilityValue(showsUnreadMail ? "Expanded" : "Collapsed")
    }

    private func toggleGroup(_ id: String) {
        withAnimation(Motion.stateChange(reduceMotion: reduceMotion)) {
            if expandedGroups.contains(id) { expandedGroups.remove(id) } else { expandedGroups.insert(id) }
        }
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
        ForEach(MailMessageAction.offered(for: loop), id: \.self) { action in
            Button("\(action.title)  \(action.key)") { actions.mail(action, loop) }
        }
        if loop.authority.isMail { Button("Snooze…  h") { actions.snooze(loop) } }
    }

    /// Superhuman-style keys on a selected message: e archives, r replies in Mail, u marks read (⇧U unread), s
    /// flags or unflags, h snoozes here. Each runs once per press; nothing is sent.
    private func pressMailKey(_ press: KeyPress) -> Bool {
        guard press.modifiers.subtracting(.shift).isEmpty, let loop = selection.flatMap(lookUp) else { return false }
        if press.characters == "h", loop.authority.isMail {
            actions.snooze(loop)
            return true
        }
        guard let action = MailMessageAction.forKey(press.characters, loop: loop)
        else { return false }
        actions.mail(action, loop)
        return true
    }

    /// Return or a double-click: edit a local task, open a message in Mail, or open or close a mail group.
    private func primaryAction(_ id: String) {
        if let loop = lookUp(id) {
            if loop.ownerActions.contains(.edit) { actions.edit(loop) }
            if loop.authority.isMail { actions.mail(.open, loop) }
        } else if MailSubjectGroup.isGroupID(id) {
            toggleGroup(id)
        }
    }

    /// What Space does to the selected row.
    enum SpaceAction: Equatable {
        /// Complete or reopen a local task in `tasks.json` (it toggles back).
        case toggleTask
        /// Ask first, then complete a reminder in Apple Reminders.
        case confirmReminder
        /// Open or close a mail group.
        case toggleGroup
    }

    /// Space completes or reopens a local task, or opens or closes a mail group. A reminder is never completed by
    /// the key alone: completing writes to Apple Reminders, the reminder then leaves the list, and the app has no
    /// reopen for it, so Space asks first. Its checkbox and "Complete in Reminders" stay as they were.
    static func spaceAction(for loop: OpenLoop?, id: String) -> SpaceAction? {
        guard let loop else { return MailSubjectGroup.isGroupID(id) ? .toggleGroup : nil }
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
        case .toggleGroup?:
            toggleGroup(id)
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
    let mailCapped: Bool

    var body: some View {
        let capped = mailCapped && group.bucket == .flaggedMail
        HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
            Text(group.bucket.title)
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.inkMuted)
            Text(verbatim: "\(group.loops.count)" + (capped ? "+" : ""))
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

/// A folded group of unread messages as an ordinary row: a chevron in the leading column where checkboxes and
/// envelopes sit, the shared subject where a message's subject sits, and how many messages share it. Clicking the
/// chevron, Space, Return, a double-click or VoiceOver's default action opens or closes it.
private struct MailGroupRow: View {
    let group: MailSubjectGroup
    let expanded: Bool
    let toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .iconRole(.disclosure)
                    .foregroundStyle(Theme.inkMuted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: OpenLoopRow.leadingColumn, height: Metrics.iconSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .help(expanded ? "Collapse these messages" : "Show these messages")
            Text(verbatim: group.title)
                .textRole(.body, lineBox: false)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Tag("\(group.loops.count) messages")
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.horizontal, Space.s2)
        .padding(.vertical, Space.s2)
        .surface(hovered ? Theme.softFill : .clear, radius: Radius.md)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(group.title), \(group.loops.count) messages"))
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }
}
