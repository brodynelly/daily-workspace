import DailyCore
import SwiftUI

/// Edits one local task in `tasks.json`: its title, due date and linked note. Saves only on Save, and closes only
/// once the edit is on disk; a failed save keeps the fields as typed and says why.
struct TaskEditSheet: View {
    @EnvironmentObject private var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var form: TaskEditForm

    init(task: TaskItem) {
        self.task = task
        _form = State(initialValue: TaskEditForm(task))
    }

    var body: some View {
        FormSheet("Edit task", description: "Saved to tasks.json in ~/.config/daily-workspace on this Mac.") {
            LabeledField("Title") {
                BoxedTextField("Task title", text: $form.title, onSubmit: save)
            }
            LabeledField("Due date") {
                HStack(spacing: Space.s3) {
                    Toggle("Set due date", isOn: $form.hasDue).toggleStyle(.quiet)
                    if form.hasDue {
                        DatePicker("Due", selection: $form.dueDate, displayedComponents: .date)
                            .labelsHidden()
                            .fixedSize()
                    }
                }
            }
            LabeledField(
                "Linked note",
                hint: form.link.isEmpty ? "Optional vault-relative path to a note in the vault." : form.link
            ) {
                BoxedTextField("Vault-relative path, optional", text: $form.link, monospaced: true, onSubmit: save)
            }
            if let error = form.error { ReasonNote(error, tone: .danger) }
            FormFooter {
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.soft)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!form.canSave)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        guard form.canSave else { return }
        if form.save(task.id, to: tasks) { dismiss() }
    }
}

/// The edit sheet's fields. They stay as typed until a save reaches `tasks.json`.
struct TaskEditForm {
    var title: String
    var hasDue: Bool
    var dueDate: Date
    var link: String
    /// Why the last Save did not reach disk, shown in the sheet, which stays open.
    var error: String?

    init(_ task: TaskItem) {
        title = task.title
        link = task.noteLink ?? ""
        let due = task.due?.date()
        hasDue = due != nil
        dueDate = due ?? Date()
    }

    var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Saves through `TaskStore.edit`. Returns true once the edit is on disk; otherwise keeps every field and
    /// records why.
    @MainActor
    mutating func save(_ id: UUID, to tasks: TaskStore) -> Bool {
        let trimmedLink = link.trimmingCharacters(in: .whitespaces)
        let saved = tasks.edit(
            id: id, title: title, due: hasDue ? LocalDay(dueDate) : nil,
            noteLink: trimmedLink.isEmpty ? nil : trimmedLink)
        error = saved ? nil : tasks.message ?? "The task could not be saved."
        return saved
    }
}
