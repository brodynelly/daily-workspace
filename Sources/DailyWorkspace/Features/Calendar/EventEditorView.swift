import SwiftUI

/// A new event or one occurrence of an existing event, as a native macOS sheet: a label-aligned form, the hint
/// and any error under it, then Delete (when editing) on the leading edge and Cancel and Save, the one primary,
/// on the trailing edge. Delete asks again before it removes anything.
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
    @FocusState private var focus: Field?

    private enum Field { case title, location }

    private static let width: CGFloat = 460

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && end > start && !calendarID.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            Text(event == nil ? "New event" : "Edit event")
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            form
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(hint)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let error { ReasonNote(error, tone: .danger) }
            }
            footer
        }
        .padding(Space.s5)
        .frame(width: Self.width)
        .onAppear(perform: load)
        .confirmationDialog("Delete this event occurrence?", isPresented: $confirmDelete) {
            Button("Delete event", role: .destructive, action: delete)
        } message: {
            Text("Removes only this occurrence from Apple Calendar.")
        }
    }

    private var form: some View {
        Form {
            TextField("Title", text: $title, prompt: Text("Event title"))
                .focused($focus, equals: .title)
            Picker("Calendar", selection: $calendarID) {
                ForEach(service.writableCalendars) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.menu)
            .fixedSize()
            Toggle("All day", isOn: $allDay)
                .toggleStyle(.checkbox)
            DatePicker("Starts", selection: $start, displayedComponents: components)
                .datePickerStyle(.compact)
            DatePicker("Ends", selection: $end, displayedComponents: components)
                .datePickerStyle(.compact)
            TextField("Location", text: $location, prompt: Text("Optional"))
                .focused($focus, equals: .location)
        }
        .formStyle(.columns)
        .textFieldStyle(.roundedBorder)
    }

    private var components: DatePickerComponents { allDay ? [.date] : [.date, .hourAndMinute] }

    private var footer: some View {
        HStack(spacing: Space.s2) {
            if event != nil {
                Button("Delete…", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.secondary)
                    .help("Remove this occurrence from Apple Calendar")
            }
            Spacer(minLength: Space.s4)
            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.secondary)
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
        } else {
            focus = .title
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
