import DailyCore
import SwiftUI

/// Edits one local task in `tasks.json`: its title, due date and linked note. Saves only on Save.
struct TaskEditSheet: View {
    @EnvironmentObject private var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var title = ""
    @State private var hasDue = false
    @State private var dueDate = Date()
    @State private var link = ""

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $title)
                    Toggle("Due date", isOn: $hasDue)
                    if hasDue {
                        DatePicker("Due", selection: $dueDate, displayedComponents: .date)
                    }
                    TextField("Linked note", text: $link, prompt: Text("Vault-relative path, optional"))
                        .help(link.isEmpty ? "A note in the vault, by its vault-relative path" : link)
                } header: {
                    Text("Edit task")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            HStack(spacing: Space.s2) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let trimmedLink = link.trimmingCharacters(in: .whitespaces)
                    tasks.edit(
                        id: task.id, title: title, due: hasDue ? LocalDay(dueDate) : nil,
                        noteLink: trimmedLink.isEmpty ? nil : trimmedLink)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], Space.s5)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            title = task.title
            link = task.noteLink ?? ""
            if let due = task.due, let date = due.date() {
                hasDue = true
                dueDate = date
            }
        }
    }
}
