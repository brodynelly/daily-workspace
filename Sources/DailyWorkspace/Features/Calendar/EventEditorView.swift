import SwiftUI

/// A new event or one occurrence of an existing event, in the shared `FormSheet` chrome: labeled fields,
/// error callout when needed, and a `FormFooter` with Delete (when editing), Cancel and Save. Delete asks
/// again before it removes anything.
struct EventEditorView: View {
    @EnvironmentObject private var service: CalendarService
    @Environment(\.dismiss) private var dismiss
    let event: AgendaEvent?
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var allDay = false
    @State private var calendarID = ""
    @State private var location = ""
    @State private var error: String?
    @State private var confirmDelete = false

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && end > start && !calendarID.isEmpty
    }

    var body: some View {
        FormSheet(event == nil ? "New event" : "Edit event", width: .form) {
            fields
            if let error { ReasonNote(error, tone: .danger) }
            footer
        }
        .onAppear(perform: load)
        .confirmationDialog("Delete this event occurrence?", isPresented: $confirmDelete) {
            Button("Delete event", role: .destructive, action: delete)
        } message: {
            Text("Removes only this occurrence from Apple Calendar.")
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            LabeledField("Title") {
                BoxedTextField("Event title", text: $title)
            }
            LabeledField("Calendar") {
                Picker("Calendar", selection: $calendarID) {
                    ForEach(service.writableCalendars) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            Toggle("All day", isOn: $allDay)
                .toggleStyle(.quiet)
            HStack(alignment: .top, spacing: Space.s4) {
                LabeledField("Starts") {
                    DatePicker("Starts", selection: $start, displayedComponents: components)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
                LabeledField("Ends") {
                    DatePicker("Ends", selection: $end, displayedComponents: components)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
            }
            LabeledField("Location") {
                BoxedTextField("Optional", text: $location)
            }
        }
    }

    private var components: DatePickerComponents { allDay ? [.date] : [.date, .hourAndMinute] }

    private var footer: some View {
        FormFooter(hint: hint) {
            if event != nil {
                Button("Delete…", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.quiet)
                    .help("Remove this occurrence from Apple Calendar")
            }
            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.soft)
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .buttonStyle(.primary)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
    }

    private var hint: String {
        if service.writableCalendars.isEmpty {
            return "No writable calendar is available. Choose one in Apple Calendar first."
        }
        if end <= start { return "The end must be after the start." }
        if event != nil { return "For repeating events, only this occurrence is changed." }
        return "Adds the event to the chosen calendar."
    }

    private func load() {
        let calendars = service.writableCalendars
        calendarID = calendars.first(where: { $0.id == event?.calendarID })?.id ?? calendars.first?.id ?? ""
        if let event {
            title = event.title
            start = event.start
            end = event.end
            allDay = event.isAllDay
            location = event.location ?? ""
        }
    }

    private func save() {
        do {
            try service.save(
                EventDraft(
                    occurrence: event?.occurrence, title: title, start: start, end: end,
                    isAllDay: allDay, calendarID: calendarID, location: location))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func delete() {
        do {
            if let event { try service.deleteEvent(event.occurrence) }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
