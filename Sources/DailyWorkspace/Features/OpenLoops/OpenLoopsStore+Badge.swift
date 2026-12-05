import DailyCore
import Foundation

extension OpenLoopsStore {
    /// The sources the Open Loops screen lists, and so the only ones its badge counts: local tasks. Mail and
    /// Reminders have their own screens (`AppSection.loopAuthorities`). `WorkspaceShellTests` pins the list.
    static var badgeAuthorities: [LoopAuthority] { AppSection.openLoops.loopAuthorities ?? [] }

    /// The Open Loops sidebar badge: open items that need you from the sources Open Loops lists
    /// (`badgeAuthorities`), or nil when the count cannot be exact. No badge is better than a wrong one: a source
    /// that has not been read yet, failed, was refused, or returned a partial read hides the badge.
    ///
    /// Luuna items are not in this store (native tickets show in Projects), so none are counted; if Open Loops
    /// lists more sources, they join `AppSection.loopAuthorities` and are counted through `needsYou`.
    var needsYouCount: Int? {
        var total = 0
        for authority in Self.badgeAuthorities {
            guard let observation = observations[authority] else { return nil }
            switch observation.state {
            case .empty, .populated:
                total += observation.value.filter(Self.needsYou).count
            case .unauthorized, .unsupported:
                continue
            case .partial, .unavailable, .uninitialized, .refused:
                return nil
            }
        }
        return total
    }

    /// Why `needsYouCount` cannot be exact, in a few words for Today's count ("Mail read capped at 100",
    /// "Reminders not read yet"): the first source, in list order, that hides the badge. Nil while the count is
    /// exact.
    var needsYouGap: String? {
        for authority in Self.badgeAuthorities {
            let name = LoopSourceSummary.name(of: authority)
            guard let observation = observations[authority] else { return "\(name) not read yet" }
            switch observation.state {
            case .empty, .populated, .unauthorized, .unsupported:
                continue
            case .partial:
                return authority == .mail && MailOpenLoopReader.isCapped(observation)
                    ? "Mail read capped at \(MailOpenLoopReader.maximumRows)" : "\(name) read in part"
            case .unavailable, .uninitialized, .refused:
                return "\(name) not read"
            }
        }
        return nil
    }

    /// Whether an item counts toward "needs you": not done in its owner, and actionable from its owner's own
    /// status (a flagged message, not an unread one).
    nonisolated static func needsYou(_ loop: OpenLoop) -> Bool {
        guard !loop.isDoneInSource else { return false }
        switch loop.authority {
        case .local, .reminders, .luuna: return true
        case .mail: return loop.nativeStatus == MailOpenLoopReader.flaggedStatus
        case .gmail: return loop.nativeStatus == GmailOpenLoopReader.starredStatus
        }
    }
}
