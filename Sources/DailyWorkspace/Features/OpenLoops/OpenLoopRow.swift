import DailyCore
import SwiftUI

/// What a row may ask the screen to do. Only local tasks and reminders accept writes, and only through their own
/// stores; the screen owns the edit sheet and the delete confirmation so the keyboard reaches them too.
struct OpenLoopRowActions {
    /// Complete or reopen a local task; complete a reminder in Apple Reminders.
    var toggle: (OpenLoop) -> Void
    var edit: (OpenLoop) -> Void
    var delete: (OpenLoop) -> Void
    /// Open a local task's linked note by its vault-relative path.
    var openNote: (String) -> Void
}

/// One open loop as a list row: a checkbox only when its owner accepts completion here (read-only Mail rows show
/// the envelope instead, never a checkbox), the title, the owner's own dates (and a reminder's list or a task's
/// linked note), then the native source and the owner's status, verbatim.
struct OpenLoopRow: View {
    let loop: OpenLoop
    /// "Today" or "Overdue", from the owner's own dates; nil for undated items and other owners.
    var timing: String?
    let actions: OpenLoopRowActions

    @State private var hovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            leading
                .frame(width: Metrics.iconSize + Space.s1)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: loop.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(loop.isDoneInSource ? Theme.inkMuted : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !meta.isEmpty || linkedNote != nil { metaLine }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hovered, !rowActions.isEmpty { hoverActions }
            Text(loop.authority.ownerName)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize()
            if !loop.nativeStatus.isEmpty {
                StatusBadge(loop.nativeStatus, tone: LoopTone.tone(for: loop))
            }
        }
        .padding(.vertical, Space.s1)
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
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(loop.isDoneInSource ? Theme.inkMuted : Theme.inkBody)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        } else if loop.authority == .mail {
            Image(systemName: "envelope")
                .font(.system(size: 12, weight: .regular))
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

    /// The owner's dates and timing, a reminder's list, and a stated project.
    private var meta: [String] {
        var parts = loop.dateLines
        if let timing { parts.append(timing) }
        if loop.authority == .reminders { parts += loop.labels.prefix(1).map { "\($0) list" } }
        if let project = loop.project { parts.append("project:\(project)") }
        return parts
    }

    private var linkedNote: String? { loop.authority == .local ? loop.sourcePath : nil }

    private var metaLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            if !meta.isEmpty {
                Text(verbatim: meta.joined(separator: " · "))
                    .foregroundStyle(Theme.inkMuted)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
