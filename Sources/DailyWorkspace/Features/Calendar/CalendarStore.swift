// EventKit predates Sendable annotations; its store is only used from the main actor here.
@preconcurrency import EventKit
import SwiftUI

struct AgendaEvent: Identifiable, Equatable {
    let identifier: String
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarID: String
    let calendarTitle: String
    let color: Color
    let location: String?
    var occurrenceDate: Date? = nil

    var occurrence: CalendarOccurrence {
        CalendarOccurrence(identifier: identifier, calendarID: calendarID, start: start, occurrenceDate: occurrenceDate)
    }
}

/// The event as it appeared when the editor opened, before any draft changes.
struct CalendarOccurrence: Equatable {
    let identifier: String
    let calendarID: String
    let start: Date
    var occurrenceDate: Date? = nil

    func matches(identifier: String, start: Date, occurrenceDate: Date?) -> Bool {
        self.identifier == identifier && self.start == start && self.occurrenceDate == occurrenceDate
    }
}

/// A calendar the user may add events to.
struct CalendarChoice: Identifiable, Equatable {
    let id: String
    let title: String
}

/// A new event (`occurrence == nil`) or an edit of one occurrence.
struct EventDraft: Equatable {
    var occurrence: CalendarOccurrence?
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarID: String
    var location: String
}

struct CalendarError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// Calendar data access. `EventKitCalendarStore` is the production implementation.
@MainActor
protocol CalendarStore: AnyObject {
    var authorization: PermissionStatus { get }
    /// Called when the underlying store reports any change.
    var onChange: (() -> Void)? { get set }
    func requestAccess() async throws
    func writableCalendars() -> [CalendarChoice]
    /// Events overlapping `start..<end`, all-day first, then by start time.
    func events(from start: Date, to end: Date) -> [AgendaEvent]
    func save(_ draft: EventDraft) throws
    func deleteEvent(_ occurrence: CalendarOccurrence) throws
}

@MainActor
final class EventKitCalendarStore: CalendarStore {
    var onChange: (() -> Void)?
    private let store = EKEventStore()
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            // The notification only says "something changed": callers refetch rather than patch.
            Task { @MainActor in self?.onChange?() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var authorization: PermissionStatus { PermissionStatus(EKEventStore.authorizationStatus(for: .event)) }

    func requestAccess() async throws {
        _ = try await store.requestFullAccessToEvents()
    }

    func writableCalendars() -> [CalendarChoice] {
        store.calendars(for: .event).filter(\.allowsContentModifications).map {
            CalendarChoice(id: $0.calendarIdentifier, title: $0.title)
        }
    }

    func events(from start: Date, to end: Date) -> [AgendaEvent] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.startDate < rhs.startDate
            }
            .map(Self.agendaEvent)
    }

    func save(_ draft: EventDraft) throws {
        guard let calendar = store.calendar(withIdentifier: draft.calendarID), calendar.allowsContentModifications
        else {
            throw CalendarError(message: "Select a writable calendar.")
        }
        let event: EKEvent
        if let occurrence = draft.occurrence {
            event = try writableEvent(for: occurrence)
        } else {
            event = EKEvent(eventStore: store)
        }
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.isAllDay
        event.calendar = calendar
        event.location = draft.location.isEmpty ? nil : draft.location
        try store.save(event, span: .thisEvent, commit: true)
    }

    func deleteEvent(_ occurrence: CalendarOccurrence) throws {
        try store.remove(writableEvent(for: occurrence), span: .thisEvent, commit: true)
    }

    private func writableEvent(for occurrence: CalendarOccurrence) throws -> EKEvent {
        guard let calendar = store.calendar(withIdentifier: occurrence.calendarID) else {
            throw CalendarError(message: "This event's calendar is no longer available.")
        }
        guard calendar.allowsContentModifications else {
            throw CalendarError(message: "This event's calendar is read-only.")
        }
        // event(withIdentifier:) returns the first occurrence of a recurring event.
        // Query the original start and require an exact match before changing anything.
        let predicate = store.predicateForEvents(
            withStart: occurrence.start.addingTimeInterval(-1), end: occurrence.start.addingTimeInterval(1),
            calendars: [calendar])
        let matches = store.events(matching: predicate).filter {
            occurrence.matches(identifier: $0.eventIdentifier, start: $0.startDate, occurrenceDate: $0.occurrenceDate)
        }
        guard matches.count < 2 else {
            throw CalendarError(message: "More than one event matches this occurrence. Refresh the agenda.")
        }
        guard let event = matches.first else {
            throw CalendarError(message: "This event occurrence changed or no longer exists.")
        }
        return event
    }

    private static func agendaEvent(_ event: EKEvent) -> AgendaEvent {
        let occurrenceSuffix = event.occurrenceDate.map { "-\($0.timeIntervalSince1970)" } ?? ""
        return AgendaEvent(
            identifier: event.eventIdentifier,
            id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)\(occurrenceSuffix)",
            title: (event.title?.isEmpty == false ? event.title : nil) ?? "Untitled event",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            calendarID: event.calendar.calendarIdentifier,
            calendarTitle: event.calendar.title,
            color: Color(cgColor: event.calendar.cgColor),
            location: (event.location?.isEmpty == false) ? event.location : nil,
            occurrenceDate: event.occurrenceDate
        )
    }
}
