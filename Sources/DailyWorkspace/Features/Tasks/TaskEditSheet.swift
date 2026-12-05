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
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $form.title)
                    Toggle("Due date", isOn: $form.hasDue)
                    if form.hasDue {
                        DatePicker("Due", selection: $form.dueDate, displayedComponents: .date)
                    }
                    TextField("Linked note", text: $form.link, prompt: Text("Vault-relative path, optional"))
                        .help(form.link.isEmpty ? "A note in the vault, by its vault-relative path" : form.link)
                } header: {
                    Text("Edit task")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            HStack(spacing: Space.s2) {
                if let error = form.error { ReasonNote(error, tone: .danger) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if form.save(task.id, to: tasks) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!form.canSave)
            }
            .padding([.horizontal, .bottom], Space.s5)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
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
