import DailyCore
import SwiftUI

/// What a row may ask the screen to do. Only local tasks and reminders accept writes, and only through their own
/// stores; the screen owns the edit sheet and the delete confirmation so the keyboard reaches them too.
struct OpenLoopRowActions {
    /// Complete or reopen a local task; complete a reminder in Apple Reminders.
    var toggle: (OpenLoop) -> Void
    /// Ask before completing a reminder from the keyboard: the write goes to Apple Reminders and cannot be undone
    /// here.
    var confirmCompleteReminder: (OpenLoop) -> Void
    var edit: (OpenLoop) -> Void
    var delete: (OpenLoop) -> Void
    /// Open a local task's linked note by its vault-relative path.
    var openNote: (String) -> Void
    /// Run a Mail action on a message (`MailMessageAction`), only from a key press or a menu choice.
    var mail: (MailMessageAction, OpenLoop) -> Void = { _, _ in }
    /// Snooze a message here (`MailSnoozeStore`); Mail and Gmail are unchanged.
    var snooze: (OpenLoop) -> Void = { _ in }
}

/// One open loop as a list row: a checkbox only when its owner accepts completion here (Mail rows show
/// the envelope instead, never a checkbox), the title, the owner's own dates (and a reminder's list or a task's
/// linked note), then the native source and the owner's status, verbatim and quiet. Only a date that is today or
/// past is toned, in the date line (`LoopMetaLine`).
struct OpenLoopRow: View {
    let loop: OpenLoop
    /// The day the owner's dates are read against ("Due Nov 24 · overdue").
    let today: LocalDay
    let actions: OpenLoopRowActions

    @State private var hovered = false

    /// The column for the checkbox, the envelope or a mail group's chevron, so every row's title lines up.
    static let leadingColumn = Metrics.iconSize + Space.s1

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            leading
                .frame(width: Self.leadingColumn)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(verbatim: loop.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(loop.isDoneInSource ? Theme.inkMuted : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !meta.isEmpty || linkedNote != nil { metaLine }
                HStack(spacing: Space.s2) {
                    Text(loop.authority.ownerName)
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                    if !loop.nativeStatus.isEmpty {
                        StatusBadge(loop.nativeStatus, tone: LoopTone.tone(for: loop))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hovered, !rowActions.isEmpty { hoverActions }
        }
        .padding(.vertical, Space.s2)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if rowActions.contains(.edit) { Button("Edit") { actions.edit(loop) } }
            if rowActions.contains(.delete) { Button("Delete") { actions.delete(loop) } }
        }
    }

    private var rowActions: [LoopAction] { loop.ownerActions }

    // MARK: Parts

    @ViewBuilder private var leading: some View {
        if let label = completionLabel {
            Button {
                actions.toggle(loop)
            } label: {
                Image(systemName: loop.isDoneInSource ? "checkmark.circle.fill" : "circle")
                    .iconRole(.control)
                    .foregroundStyle(loop.isDoneInSource ? Theme.inkMuted : Theme.inkBody)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        } else if loop.authority.isMail {
            Image(systemName: "envelope")
                .font(.system(size: TextRole.bodySmall.size))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
        }
    }

    /// The checkbox's words, or nil when the owner does not accept completion from this app.
    private var completionLabel: String? {
        if rowActions.contains(.complete) { return "Complete \(loop.title)" }
        if rowActions.contains(.reopen) { return "Reopen \(loop.title)" }
        if rowActions.contains(.completeReminder) { return "Complete \(loop.title) in Apple Reminders" }
        return nil
    }

    /// The owner's dates and timing (today or overdue, from those dates), a reminder's list, and a stated project.
    private var meta: LoopMetaLine {
        var extras: [String] = []
        if loop.authority == .reminders { extras += loop.labels.prefix(1).map { "\($0) list" } }
        if let project = loop.project { extras.append("project:\(project)") }
        return LoopMetaLine(
            dates: loop.dateWords(today: today), timing: loop.timing(today: today), extras: extras,
            sourceDates: loop.dateLines)
    }

    private var linkedNote: String? { loop.authority == .local ? loop.sourcePath : nil }

    private var metaLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            if !meta.isEmpty { meta }
            if let note = linkedNote {
                Button {
                    actions.openNote(note)
                } label: {
                    Label(NotePath.title(note), systemImage: "doc.text")
                        .lineLimit(1)
                }
                .buttonStyle(.text)
                .help("Open linked note \(note)")
                .accessibilityLabel("Open linked note \(NotePath.title(note))")
                .accessibilityValue(note)
            }
        }
        .textRole(.bodySmall, lineBox: false)
        .controlSize(.small)
    }

    private var hoverActions: some View {
        HStack(spacing: Space.s1) {
            if rowActions.contains(.edit) {
                Button {
                    actions.edit(loop)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .help("Edit \(loop.title)")
            }
            if rowActions.contains(.delete) {
                Button {
                    actions.delete(loop)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .help("Delete \(loop.title) from tasks.json")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
    }
}
