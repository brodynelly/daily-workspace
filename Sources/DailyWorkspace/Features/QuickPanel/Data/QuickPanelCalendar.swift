import SwiftUI

/// A read-only snapshot, independent of the Calendar screen's browsed day.
enum QuickPanelCalendarSnapshot: Equatable {
    case access(PermissionStatus)
    case agenda(events: [AgendaEvent], next: AgendaEvent?)
}

/// The caller obtains a fresh snapshot from CalendarService.todayAgenda when showing the panel.
/// Opening settings is always user-initiated; rendering never requests EventKit authorization.
struct QuickPanelCalendar: View {
    let snapshot: QuickPanelCalendarSnapshot
    let openSettings: () -> Void
    private typealias Ink = PascalInk

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch snapshot {
            case .access(let status):
                accessState(status)
            case .agenda(let events, let next):
                label("Today")
                if events.isEmpty {
                    quiet("No events today.")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(events) { event in
                            HStack(alignment: .firstTextBaseline, spacing: PascalMetrics.rowSpacing) {
                                Text(time(for: event))
                                    .panelText(.callout)
                                    .monospacedDigit()
                                    .foregroundStyle(Ink.secondary)
                                    .frame(minWidth: 116, alignment: .leading)
                                Text(event.title)
                                    .panelText(.body)
                                    .foregroundStyle(Ink.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                label("Next event")
                    .padding(.top, 6)
                if let next {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(next.title)
                            .panelText(.body, weight: .medium)
                            .foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(
                            next.isAllDay
                                ? "All day · \(next.start.formatted(date: .abbreviated, time: .omitted))"
                                : next.start.formatted(date: .abbreviated, time: .shortened)
                        )
                        .panelText(.callout)
                        .foregroundStyle(Ink.secondary)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    quiet("No upcoming events in the next 7 days.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A quiet section label inside the card (11 pt semibold, secondary, sentence case).
    private func label(_ text: String) -> some View {
        Text(text)
            .panelText(.section)
            .foregroundStyle(Ink.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .panelText(.subtitle)
            .foregroundStyle(Ink.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .panelText(.subtitle)
            .foregroundStyle(Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func accessState(_ status: PermissionStatus) -> some View {
        switch status {
        case .notRequested:
            message("Calendar access has not been requested. Connect it in Daily Workspace Settings → Permissions.")
            actionButton("Open Settings…", action: openSettings)
        case .denied:
            message("Calendar access is off. Enable it in System Settings → Privacy & Security → Calendars.")
            actionButton("Open System Settings…") { SystemSettingsPane.calendars.open() }
        case .restricted:
            message("Calendar access is restricted on this Mac.")
            actionButton("Open System Settings…") { SystemSettingsPane.calendars.open() }
        case .unavailable:
            quiet("Calendar is unavailable right now.")
        case .authorized:
            quiet("No calendar events available.")
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
        return Button(action: action) {
            Text(title)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(Ink.title)
                .padding(.horizontal, 10)
                .frame(height: PascalMetrics.controlSize)
                .background(shape.fill(Ink.header))
                .overlay(shape.strokeBorder(Ink.subtleRule, lineWidth: 0.5))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func time(for event: AgendaEvent) -> String {
        guard !event.isAllDay else { return "All day" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}
