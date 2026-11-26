import DailyCore
import SwiftUI

/// The Open Loops list: "Needs you" first, then unread mail folded by subject (each group collapsed with its count),
/// then other and done items. A native list, so rows select, hover and take the keyboard: Space completes or reopens
/// the selected row (or opens a mail group), Return or a double-click edits a local task (or opens a group), and
/// Delete asks to delete a local task. Every write goes through `actions` to the owner's own store.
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

    var body: some View {
        List(selection: $selection) {
            Section {
                if sections.needsYou.isEmpty {
                    Text(nothingNeedsYou)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .selectionDisabled()
                }
                ForEach(sections.needsYou) { row($0) }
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
        .onKeyPress(.space) { toggleSelection() ? .handled : .ignored }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Open loops")
    }

    private var unreadMail: some View {
        Section {
            if showsUnreadMail {
                ForEach(sections.unreadMail) { group in
                    if group.isSingle, let loop = group.loops.first {
                        row(loop)
                    } else {
                        DisclosureGroup(isExpanded: expansion(of: group.id)) {
                            ForEach(group.loops) { row($0) }
                        } label: {
                            MailGroupLabel(group: group)
                        }
                    }
                }
            }
        } header: {
            unreadMailHeader(count: sections.unreadMailCount).padding(.top, Space.s3)
        }
    }

    private func row(_ loop: OpenLoop) -> some View {
        OpenLoopRow(loop: loop, timing: loop.timing(today: today), actions: actions)
    }

    /// A count, with "+" when Mail stopped at its cap and Mail items (or flagged mail beyond the cap) belong here.
    private func count(_ items: [OpenLoop], flaggedMailListed: Bool) -> String {
        let capped = mailCapped && (flaggedMailListed || items.contains { $0.authority == .mail })
        return "\(items.count)" + (capped ? "+" : "")
    }

    private func unreadMailHeader(count: Int) -> some View {
        Button {
            showsUnreadMail.toggle()
        } label: {
            HStack(spacing: Space.s1Half) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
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

    private func expansion(of id: String) -> Binding<Bool> {
        Binding {
            expandedGroups.contains(id)
        } set: { expanded in
            if expanded { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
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
    }

    /// Return or a double-click: edit a local task, or open or close a mail group.
    private func primaryAction(_ id: String) {
        if let loop = lookUp(id) {
            if loop.ownerActions.contains(.edit) { actions.edit(loop) }
        } else if id.hasPrefix("subject:") {
            expansion(of: id).wrappedValue.toggle()
        }
    }

    /// Space: complete or reopen the selected row where its owner accepts that, or open or close a mail group.
    private func toggleSelection() -> Bool {
        guard let id = selection else { return false }
        guard let loop = lookUp(id) else {
            guard id.hasPrefix("subject:") else { return false }
            expansion(of: id).wrappedValue.toggle()
            return true
        }
        let completes: Set<LoopAction> = [.complete, .reopen, .completeReminder]
        guard loop.ownerActions.contains(where: completes.contains) else { return false }
        actions.toggle(loop)
        return true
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
        HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
            Text(title).textRole(.overline, lineBox: false).foregroundStyle(Theme.inkBody)
            Text(verbatim: count).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A folded group of unread messages: the shared subject and how many messages share it. Expanding lists each one.
private struct MailGroupLabel: View {
    let group: MailSubjectGroup

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: "tray.full")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            Text(verbatim: group.title)
                .textRole(.body, lineBox: false)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: "\(group.loops.count) messages")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .monospacedDigit()
        }
        .padding(.vertical, Space.s1)
        .accessibilityElement(children: .combine)
    }
}
