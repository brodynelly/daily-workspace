import DailyCore
import SwiftUI

/// Adds one item to an explicit owner: a local task to `tasks.json`, or a reminder to Apple Reminders. Project
/// issues and plans belong to Luuna/Missions, not this form. The form closes only after the owner accepted the item.
struct LoopComposer: View {
    enum Owner: Hashable {
        case task, reminder

        var title: String { self == .task ? "New task" : "New reminder" }

        /// Where the item goes, said before it is added.
        var destination: String {
            switch self {
            case .task: return "Saved to tasks.json in ~/.config/daily-workspace on this Mac."
            case .reminder: return "Added to your default Apple Reminders list. It syncs through your Apple account."
            }
        }
    }

    let owner: Owner
    let close: () -> Void

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tasks: TaskStore
    @EnvironmentObject private var reminders: RemindersService
    @State private var title = ""
    @State private var dueToday = true
    @State private var saving = false
    @State private var fieldHovered = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2Half) {
            if owner == .reminder, reminders.status != .authorized {
                RemindersAccessState()
                HStack {
                    Spacer(minLength: 0)
                    Button("Cancel", action: close)
                        .buttonStyle(.soft)
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                HStack(spacing: Space.s2) {
                    TextField(owner.title, text: $title, prompt: Text(owner == .task ? "Task title" : "Reminder title"))
                        .textFieldStyle(.plain)
                        .font(TextRole.body.font)
                        .foregroundStyle(Theme.ink)
                        .labelsHidden()
                        .padding(.horizontal, Space.s3)
                        .padding(.vertical, Space.s1Half)
                        .frame(minHeight: Metrics.controlMd)
                        .fieldSurface(focused: focused, hovered: fieldHovered)
                        .onHover { fieldHovered = $0 }
                        .focused($focused)
                        .onSubmit(add)
                        .accessibilityLabel(owner == .task ? "Task title" : "Reminder title")
                    Toggle("Due today", isOn: $dueToday).toggleStyle(.quiet)
                    Button("Cancel", action: close)
                        .buttonStyle(.soft)
                        .keyboardShortcut(.cancelAction)
                    Button("Add", action: add)
                        .buttonStyle(.primary)
                        .disabled(saving || trimmed.isEmpty)
                }
                Text(owner.destination)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.s4)
        .cardSurface(radius: Radius.lg)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(owner.title)
        .onAppear { focused = true }
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        let text = trimmed
        guard !text.isEmpty, !saving else { return }
        switch owner {
        case .task:
            if tasks.add(title: text, due: dueToday ? model.today : nil) { finish() }
        case .reminder:
            saving = true
            Task {
                let added = await reminders.add(text, due: dueToday ? Date() : nil)
                saving = false
                if added { finish() }
            }
        }
    }

    private func finish() {
        title = ""
        close()
    }
}

/// Apple Reminders before it can be read, where the reminders would be listed: what access gives, then the one
/// control that grants it (the permission request, or System Settings once denied). Reuses `PermissionPrompt`'s
/// wording.
struct RemindersAccessState: View {
    @EnvironmentObject private var reminders: RemindersService
    @EnvironmentObject private var loops: OpenLoopsStore

    private let kind = PermissionPrompt.Kind.reminders

    var body: some View {
        EmptyState(
            title, description: description, systemImage: "list.bullet.circle",
            tone: reminders.status == .unavailable ? .interrupted : .attention
        ) {
            switch reminders.status {
            case .notRequested:
                Button(LoopSourceSummary.Fix.allowReminders.title) {
                    Task {
                        await reminders.requestAccess()
                        await loops.refresh()
                    }
                }
                .buttonStyle(.primary)
            case .denied, .restricted:
                Button("Open System Settings") { kind.pane.open() }.buttonStyle(.soft)
            case .authorized, .unavailable:
                EmptyView()
            }
        }
    }

    private var title: String {
        switch reminders.status {
        case .notRequested, .authorized: return "Connect Apple Reminders"
        case .denied: return "Reminders access is off"
        case .restricted: return "Reminders access is restricted"
        case .unavailable: return "Reminders is unavailable"
        }
    }

    private var description: String {
        switch reminders.status {
        case .notRequested, .authorized: return kind.purpose
        case .denied:
            return
                "Turn it on in System Settings → Privacy & Security → Reminders. Local tasks and Luuna/Missions still work."
        case .restricted:
            return "Access to Reminders is restricted on this Mac. Local tasks and Luuna/Missions still work."
        case .unavailable: return "Reminders is unavailable right now. Local tasks and Luuna/Missions still work."
        }
    }
}
