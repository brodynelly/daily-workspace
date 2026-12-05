import DailyCore
import Foundation

// Small value types local to the Assistant. The app maps its real models onto these.

struct ToolNoteHit: Codable, Equatable, Sendable {
    var path: String
    var title: String
    var snippet: String
}

/// Notes matching a search. `incomplete` when part of the vault could not be read, so other notes may match.
struct ToolNoteSearch: Codable, Equatable, Sendable {
    var hits: [ToolNoteHit]
    var incomplete: Bool
}

struct ToolNote: Codable, Equatable, Sendable {
    var path: String
    var text: String
    /// True when the note is longer than the bytes returned.
    var truncated: Bool
}

struct ToolLoopRow: Codable, Equatable, Sendable {
    /// The record ID in its owning source (for example a local task ID).
    var id: String
    /// The owner: `local` or `reminders`.
    var source: String
    var title: String
    /// The owner's status, verbatim (for example a reminder completion state).
    var status: String
    var project: String?
    var path: String?
    var scheduled: String?
    var deadline: String?
    var observedAt: Date
}

/// A Luuna/Missions project ticket. Board placement is not a ticket status.
struct ToolNativeTicket: Codable, Equatable, Sendable {
    var id: String
    var source: String
    var title: String
    var status: String?
    var boardColumn: String?
    var observedAt: Date
}

/// Bounded, citeable project hubs, separate from the availability of their source.
struct ToolProjectListing: Codable, Equatable, Sendable {
    var slug: String
    var title: String
    var path: String
}

struct ToolProjectInventory: Codable, Equatable, Sendable {
    /// `populated`, `empty`, `partial`, `unsupported`, `unavailable`, `unauthorized`, `uninitialized`,
    /// `refused`, or `not_read`.
    var state: String
    var projects: [ToolProjectListing]
    var truncated: Bool
    var reason: String?
}

struct ToolProject: Codable, Equatable, Sendable {
    var slug: String
    var title: String
    var hubPath: String
    var summary: String?
    var decisions: [String]
    var checkouts: [String]
    var openLoops: [ToolLoopRow]
    var nativeTickets: [ToolNativeTicket]
    /// Bound native work that could not be read; `nativeTickets == []` alone must not mean "no tickets".
    var nativeTicketsUnavailable: String?
    var relatedNotes: [String]
    var latestRestart: RestartRecord?
}

struct ToolEvent: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendar: String
    var location: String?
}

/// Something a tool returned that a claim can cite: a vault path or a source record ID.
struct ToolCitation: Hashable, Sendable {
    enum Kind: String, Sendable {
        case path, record
    }

    let kind: Kind
    let value: String
}

/// A day's daily note where Brody's settings put it. `text` is nil when the note doesn't exist yet.
struct ToolDailyNote: Codable, Equatable, Sendable {
    var day: String
    var path: String
    var exists: Bool
    var text: String?
    var truncated: Bool
}

/// Notes brought back into view. `incomplete` means part of the vault could not be listed, so others may exist.
/// Notes that link to a note. `incomplete` when part of the vault could not be read, so some may be missing.
struct ToolBacklinks: Codable, Equatable, Sendable {
    var notes: [ToolNoteHit]
    var incomplete: Bool
}

struct ToolResurfacing: Codable, Equatable, Sendable {
    var notes: [ToolResurfacedNote]
    var incomplete: Bool
}

/// A note brought back into view, with how long it has been untouched.
struct ToolResurfacedNote: Codable, Equatable, Sendable {
    var path: String
    var title: String
    var ageDays: Int?
    var snippet: String
}
