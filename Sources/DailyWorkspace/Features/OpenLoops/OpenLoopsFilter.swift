import DailyCore
import Foundation

/// Which owner the Open Loops list shows.
enum LoopSourceFilter: String, CaseIterable, Hashable, Sendable {
    case all, local, reminders, luuna, mail

    /// The owner this filter keeps, or nil for every owner.
    var authority: LoopAuthority? {
        switch self {
        case .all: return nil
        case .local: return .local
        case .reminders: return .reminders
        case .luuna: return .luuna
        case .mail: return .mail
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

    /// `loops` in their given order, keeping only those that pass every filter.
    func apply(to loops: [OpenLoop]) -> [OpenLoop] {
        loops.filter { loop in
            (source.authority.map { loop.authority == $0 } ?? true)
                && (project.map { loop.project == $0 } ?? true)
                && (showDone || !loop.isDoneInSource)
        }
    }

    /// The project slugs the owners state on `loops`, sorted, each once.
    static func projects(in loops: [OpenLoop]) -> [String] {
        Set(loops.compactMap(\.project)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// True when nothing is filtered out except done items.
    var isDefault: Bool { self == OpenLoopsFilter() }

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
        case .luuna, .mail:
            return []
        }
    }

    /// The owner's dates, as supplied by that source.
    var dateLines: [String] {
        guard authority != .mail else { return [] }
        return [
            scheduled.map { "Scheduled \($0.raw)" },
            deadline.map { "Due \($0.raw)" },
            closed.map { "Closed \($0.raw)" },
        ].compactMap { $0 }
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
        }
    }
}
