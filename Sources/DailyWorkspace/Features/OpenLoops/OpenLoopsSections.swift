import DailyCore
import Foundation

/// The Open Loops list in reading order: what needs you, then other items, then done items.
///
/// Presentation only. Where an item goes follows its owner's own status (`OpenLoopsStore.needsYou`), never its
/// title text. Items keep the order they were given.
struct OpenLoopsSections: Equatable {
    /// Not done, and actionable from the owner's own status: local tasks and reminders.
    private(set) var needsYou: [OpenLoop] = []
    /// Not done, but not actionable (no source reports such a status today).
    private(set) var other: [OpenLoop] = []
    /// Items their owner marks finished; present only when the filter includes them.
    private(set) var done: [OpenLoop] = []

    init(_ loops: [OpenLoop]) {
        for loop in loops {
            if loop.isDoneInSource {
                done.append(loop)
            } else if OpenLoopsStore.needsYou(loop) {
                needsYou.append(loop)
            } else {
                other.append(loop)
            }
        }
    }

    var isEmpty: Bool { needsYou.isEmpty && other.isEmpty && done.isEmpty }
}

extension OpenLoop {
    /// "today" when one of the item's own dates is today, "overdue" when all of them are before it. Only for open
    /// local tasks and reminders, from their own dates; nil otherwise.
    @MainActor func timing(today: LocalDay) -> String? {
        guard authority == .local || authority == .reminders, !isDoneInSource else { return nil }
        let days = OpenLoopsStore.ownDays(of: self)
        guard !days.isEmpty else { return nil }
        if days.contains(today) { return LoopTiming.today }
        return days.allSatisfy { $0 < today } ? LoopTiming.overdue : nil
    }
}

/// "Needs you" split by when it is due, from the owner's own dates, as Things' Today and Reminders' Scheduled
/// list do: overdue, today, upcoming, then undated items. Presentation only: a bucket never changes an item's
/// status, and items keep the order they were given inside each bucket.
struct NeedsYouGroup: Identifiable, Equatable {
    enum Bucket: Int, CaseIterable, Comparable {
        case overdue, today, upcoming, noDate

        var title: String {
            switch self {
            case .overdue: return "Overdue"
            case .today: return "Today"
            case .upcoming: return "Upcoming"
            case .noDate: return "No date"
            }
        }

        static func < (lhs: Bucket, rhs: Bucket) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let bucket: Bucket
    let loops: [OpenLoop]

    var id: Bucket { bucket }

    /// The non-empty buckets of `needsYou`, in bucket order, read against `today`.
    @MainActor static func groups(_ needsYou: [OpenLoop], today: LocalDay) -> [NeedsYouGroup] {
        var members: [Bucket: [OpenLoop]] = [:]
        for loop in needsYou { members[bucket(of: loop, today: today), default: []].append(loop) }
        return Bucket.allCases.compactMap { bucket in
            members[bucket].map { NeedsYouGroup(bucket: bucket, loops: $0) }
        }
    }

    /// A local task or reminder goes by its own dates: overdue when all of them are past,
    /// today when one is today, upcoming when one is later, and no date when it has none.
    @MainActor static func bucket(of loop: OpenLoop, today: LocalDay) -> Bucket {
        switch loop.timing(today: today) {
        case LoopTiming.overdue?: return .overdue
        case LoopTiming.today?: return .today
        default: return OpenLoopsStore.ownDays(of: loop).isEmpty ? .noDate : .upcoming
        }
    }
}
