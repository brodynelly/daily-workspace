import DailyCore
import Foundation

/// The Open Loops list in reading order: what needs you, then unread mail grouped by subject, then done items.
///
/// Presentation only. Where an item goes follows its owner's own status (`OpenLoopsStore.needsYou` and Mail's
/// `Unread`), never its subject text. Items keep the order they were given, except that flagged mail (undated)
/// follows the local tasks and reminders in "Needs you".
struct OpenLoopsSections: Equatable {
    /// Not done, and actionable from the owner's own status: local tasks, reminders and flagged mail.
    private(set) var needsYou: [OpenLoop] = []
    /// Unread mail, grouped by subject: single messages first, then groups, largest first.
    private(set) var unreadMail: [MailSubjectGroup] = []
    /// Not done, but neither actionable nor unread mail (no source reports such a status today).
    private(set) var other: [OpenLoop] = []
    /// Items their owner marks finished; present only when the filter includes them.
    private(set) var done: [OpenLoop] = []

    init(_ loops: [OpenLoop]) {
        var unread: [OpenLoop] = []
        var flagged: [OpenLoop] = []
        for loop in loops {
            if loop.isDoneInSource {
                done.append(loop)
            } else if OpenLoopsStore.needsYou(loop) {
                // Local tasks and reminders (dated first) lead; flagged mail, which has no dates, follows them.
                if loop.authority == .mail { flagged.append(loop) } else { needsYou.append(loop) }
            } else if loop.authority == .mail, loop.nativeStatus == MailOpenLoopReader.unreadStatus {
                unread.append(loop)
            } else {
                other.append(loop)
            }
        }
        needsYou += flagged
        unreadMail = MailSubjectGroup.groups(unread)
    }

    var unreadMailCount: Int { unreadMail.reduce(0) { $0 + $1.loops.count } }
    var isEmpty: Bool { needsYou.isEmpty && unreadMail.isEmpty && other.isEmpty && done.isEmpty }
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

/// Messages whose subjects match once their numbers are set aside ("[ATLAS] Issue … status updated"), so tracker
/// and digest mail folds into one row with a count. The group's title is that shared subject; every message keeps
/// its own subject verbatim. Grouping never decides a status.
struct MailSubjectGroup: Identifiable, Equatable {
    /// A lone message's own id (so it is selected like any row), or `subject:` and the shared subject.
    let id: String
    /// A lone message's subject, or the shared subject with "…" where the messages' numbers differ.
    let title: String
    let loops: [OpenLoop]

    var isSingle: Bool { loops.count == 1 }

    /// Whether a list selection is a group's row rather than a message.
    static func isGroupID(_ id: String) -> Bool { id.hasPrefix(groupPrefix) }

    private static let groupPrefix = "subject:"

    /// `loops` grouped by `template(for:)`, ignoring case. Single messages come first (they are the ones most likely
    /// written by a person), in the given order; then the groups, largest first, ties in the given order.
    static func groups(_ loops: [OpenLoop]) -> [MailSubjectGroup] {
        var keys: [String] = []
        var members: [String: [OpenLoop]] = [:]
        var titles: [String: String] = [:]
        for loop in loops {
            let template = template(for: loop.title)
            let key = template.lowercased()
            if members[key] == nil {
                keys.append(key)
                titles[key] = template
            }
            members[key, default: []].append(loop)
        }
        let groups = keys.map { key -> MailSubjectGroup in
            let loops = members[key] ?? []
            if loops.count == 1, let loop = loops.first {
                return MailSubjectGroup(id: loop.id, title: loop.title, loops: loops)
            }
            return MailSubjectGroup(id: groupPrefix + key, title: titles[key] ?? key, loops: loops)
        }
        let singles = groups.filter(\.isSingle)
        let folded = groups.enumerated().filter { !$0.element.isSingle }
            .sorted { lhs, rhs in
                lhs.element.loops.count != rhs.element.loops.count
                    ? lhs.element.loops.count > rhs.element.loops.count : lhs.offset < rhs.offset
            }
            .map(\.element)
        return singles + folded
    }

    /// The subject without reply and forward prefixes, with every word that holds a digit replaced by "…" (the
    /// brackets and punctuation around it stay: "#12:" → "#…:", "[DW-7]" → "[…]") and repeated "…" words merged.
    static func template(for subject: String) -> String {
        var text = Substring(subject.trimmingCharacters(in: .whitespacesAndNewlines))
        while let prefix = replyPrefixes.first(where: { text.lowercased().hasPrefix($0) }) {
            text = text.dropFirst(prefix.count).drop(while: \.isWhitespace)
        }
        var words: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            let masked = mask(word)
            if masked == ellipsis, words.last == ellipsis { continue }
            words.append(masked)
        }
        return words.isEmpty ? subject : words.joined(separator: " ")
    }

    private static let ellipsis = "…"
    private static let replyPrefixes = ["re:", "fwd:", "fw:"]

    private static func mask(_ word: Substring) -> String {
        guard word.contains(where: \.isNumber) else { return String(word) }
        let isPunctuation = { (character: Character) in !character.isLetter && !character.isNumber }
        let lead = word.prefix(while: isPunctuation)
        let trail = String(word.reversed().prefix(while: isPunctuation).reversed())
        return lead + ellipsis + trail
    }
}

/// "Needs you" split by when it is due, from the owner's own dates, as Things' Today and Reminders' Scheduled
/// list do: overdue, today, upcoming, then undated items, then flagged mail (which has no dates). Presentation
/// only: a bucket never changes an item's status, and items keep the order they were given inside each bucket.
struct NeedsYouGroup: Identifiable, Equatable {
    enum Bucket: Int, CaseIterable, Comparable {
        case overdue, today, upcoming, noDate, flaggedMail

        var title: String {
            switch self {
            case .overdue: return "Overdue"
            case .today: return "Today"
            case .upcoming: return "Upcoming"
            case .noDate: return "No date"
            case .flaggedMail: return "Flagged mail"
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

    /// Mail is flagged mail; a local task or reminder goes by its own dates: overdue when all of them are past,
    /// today when one is today, upcoming when one is later, and no date when it has none.
    @MainActor static func bucket(of loop: OpenLoop, today: LocalDay) -> Bucket {
        if loop.authority == .mail { return .flaggedMail }
        switch loop.timing(today: today) {
        case LoopTiming.overdue?: return .overdue
        case LoopTiming.today?: return .today
        default: return OpenLoopsStore.ownDays(of: loop).isEmpty ? .noDate : .upcoming
        }
    }
}
