import DailyCore
import Foundation

/// Which owner the Open Loops list shows.
enum LoopSourceFilter: String, CaseIterable, Hashable, Sendable {
    case all, local, reminders, luuna, mail, gmail

    /// The owner this filter keeps, or nil for every owner.
    var authority: LoopAuthority? {
        switch self {
        case .all: return nil
        case .local: return .local
        case .reminders: return .reminders
        case .luuna: return .luuna
        case .mail: return .mail
        case .gmail: return .gmail
        }
    }

    var title: String { authority?.ownerName ?? "All" }

    /// The choices the Open Loops filter offers: all, then each source this screen lists
    /// (`OpenLoopsStore.authorities`). A source the store never reads (Luuna) is not offered, because choosing it
    /// could only ever show an empty list.
    @MainActor static var offered: [LoopSourceFilter] {
        [.all] + allCases.filter { $0.authority.map(OpenLoopsStore.authorities.contains) ?? false }
    }
}

/// The Open Loops list's filters: one source (or all), one project slug (or all), and whether finished items show.
struct OpenLoopsFilter: Equatable, Sendable {
    var source: LoopSourceFilter = .all
    /// A project slug as the owner states it; nil for every project.
    var project: String?
    var showDone = false
    /// The Mail screen's split inbox. It is shown by its own tabs, so it is not part of `summary` or `isDefault`.
    var mailSplit: MailSplit = .all
    /// The Mail screen's search: words that must all appear in the subject or project, case and accents ignored.
    var query = ""

    /// `loops` in their given order, keeping only those that pass every filter.
    func apply(to loops: [OpenLoop]) -> [OpenLoop] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return loops.filter { loop in
            (source.authority.map { loop.authority == $0 } ?? true)
                && (project.map { loop.project == $0 } ?? true)
                && (showDone || !loop.isDoneInSource)
                && mailSplit.keeps(loop)
                && words.allSatisfy { word in
                    [loop.title, loop.project ?? ""].contains {
                        $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    }
                }
        }
    }

    /// The project slugs the owners state on `loops`, sorted, each once.
    static func projects(in loops: [OpenLoop]) -> [String] {
        Set(loops.compactMap(\.project)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// True when nothing is filtered out except done items.
    var isDefault: Bool {
        var plain = self
        plain.mailSplit = .all
        plain.query = ""
        return plain == OpenLoopsFilter()
    }

    /// What a changed filter shows, in words ("Mail, project:alpha, done items included"); nil for the default.
    var summary: String? {
        guard !isDefault else { return nil }
        var parts: [String] = []
        if source != .all { parts.append(source.title) }
        if let project { parts.append("project:\(project)") }
        if showDone { parts.append("done items included") }
        return parts.joined(separator: ", ")
    }
}

/// What a row may do. Writes go only to the app's own stores; Mail and Luuna have no actions here.
enum LoopAction: Hashable, Sendable {
    case complete
    case reopen
    case edit
    case delete
    case completeReminder

}

extension OpenLoop {
    /// The actions its owner accepts from this app.
    var ownerActions: [LoopAction] {
        switch authority {
        case .local:
            return [isDoneInSource ? .reopen : .complete, .edit, .delete]
        case .reminders:
            return isDoneInSource ? [] : [.completeReminder]
        case .luuna, .mail, .gmail:
            return []
        }
    }

    /// The owner's dates as the source wrote them ("Due 2026-11-24 10:00"): the tooltip of the date line.
    var dateLines: [String] {
        guard !authority.isMail else { return [] }
        return [
            scheduled.map { "Scheduled \($0.raw)" },
            deadline.map { "Due \($0.raw)" },
            closed.map { "Closed \($0.raw)" },
        ].compactMap { $0 }
    }

    /// The owner's dates in the one format every row uses (`DueDateText`): "Due Nov 24", "Due Nov 26, 10:00 AM",
    /// "Scheduled Dec 2, 2027". Read from the owner's own date fields, never inferred.
    func dateWords(today: LocalDay, calendar: Calendar = .current) -> [String] {
        guard !authority.isMail else { return [] }
        let now = today.date(in: calendar) ?? Date()
        return [
            scheduled.map { Self.words("Scheduled", $0, today: now, calendar: calendar) },
            deadline.map { Self.words("Due", $0, today: now, calendar: calendar) },
            closed.map { Self.words("Closed", $0, today: now, calendar: calendar) },
        ].compactMap { $0 }
    }

    /// "Due Nov 24" from `DueDateText`, with the verb swapped for scheduled and closed dates and the time added
    /// when the owner recorded one (a reminder due at midnight has none, as its source text says).
    private static func words(_ verb: String, _ date: LoopDate, today: Date, calendar: Calendar) -> String {
        let day = date.instant ?? date.localDay.date(in: calendar) ?? today
        var text = DueDateText.label(due: day, today: today, calendar: calendar)
        if verb != "Due", text.hasPrefix("Due ") { text = verb + text.dropFirst("Due".count) }
        guard let hour = date.hour, hour != 0 || (date.minute ?? 0) != 0,
            let moment = date.instant
                ?? calendar.date(
                    from: DateComponents(
                        year: date.year, month: date.month, day: date.day, hour: hour, minute: date.minute ?? 0))
        else { return text }
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = calendar.locale ?? .autoupdatingCurrent
        return "\(text), \(moment.formatted(time))"
    }
}

extension LoopAuthority {
    /// The owner's name as the source tag shows it.
    var ownerName: String {
        switch self {
        case .local: return "Local"
        case .reminders: return "Reminders"
        case .luuna: return "Luuna"
        case .mail: return "Mail"
        case .gmail: return "Gmail"
        }
    }
}
