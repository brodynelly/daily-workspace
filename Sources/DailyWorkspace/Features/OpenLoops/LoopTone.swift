import DailyCore

/// The tone of an owner's native status. Badge text stays verbatim.
///
/// Every status the listed owners report is quiet: an open local task (`open`), an incomplete reminder
/// (`incomplete`), Mail's `Flagged` and `Unread`, and anything finished. Open is the ordinary state of a list of open
/// loops, so it never shouts; an undated task must not look as urgent as an overdue one. What does need attention
/// (a due date that is today or past) is said by the row's own date line in its tone (`LoopTiming`), from the
/// owner's dates. Unknown statuses, including Luuna's, stay neutral rather than inferred, and finished items are
/// not success: success requires verified evidence.
enum LoopTone {
    static func tone(authority: LoopAuthority, nativeStatus: String) -> Tone {
        switch authority {
        case .local, .reminders, .luuna, .mail, .gmail: return .neutral
        }
    }

    static func tone(for loop: OpenLoop) -> Tone {
        tone(authority: loop.authority, nativeStatus: loop.nativeStatus)
    }
}

/// When a dated local task or reminder falls, from its owner's own dates: "today" or "overdue". Only these two
/// are toned: overdue in the danger tone, today in the attention tone, each with its mark and the word.
enum LoopTiming {
    static let today = "today"
    static let overdue = "overdue"

    static func tone(_ timing: String) -> Tone {
        timing == overdue ? .danger : .attention
    }
}
