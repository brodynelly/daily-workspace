import Foundation

/// Everything detectors may look at, built by the app from its adapters before each sweep
/// (`SentinelSnapshotBuilder`). Plain values only, so detectors are pure and testable. Mail, Gmail and Org are never
/// part of it. The Assistant also never reads Mail or Gmail.
public struct SentinelSnapshot: Sendable {
    /// Whether a source could be read. A source that is not `.available` produces no candidates and is never read as
    /// "nothing to do" (AGENTS.md: distinct source states).
    public enum SourceState: Hashable, Sendable {
        case available
        case unavailable(String)
    }

    public struct DailyNote: Hashable, Sendable {
        public var path: String
        public var exists: Bool
        /// True when the note's daily section (the one the Quick Panel writes under) has no text yet.
        public var dailySectionEmpty: Bool

        public init(path: String, exists: Bool, dailySectionEmpty: Bool) {
            self.path = path
            self.exists = exists
            self.dailySectionEmpty = dailySectionEmpty
        }
    }

    public struct Note: Hashable, Sendable {
        public var path: String
        public var modified: Date

        public init(path: String, modified: Date) {
            self.path = path
            self.modified = modified
        }
    }

    /// A recent daily note with its text, for the commitments detector. Text never leaves the Mac from here.
    public struct DailyText: Hashable, Sendable {
        public var path: String
        public var date: Date
        public var text: String

        public init(path: String, date: Date, text: String) {
            self.path = path
            self.date = date
            self.text = text
        }
    }

    public struct Event: Hashable, Sendable {
        public var id: String
        public var title: String
        public var start: Date
        public var end: Date
        public var isAllDay: Bool
        /// A note linked to the event, when one is known.
        public var notePath: String?

        public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool, notePath: String? = nil) {
            self.id = id
            self.title = title
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
            self.notePath = notePath
        }
    }

    public struct Ticket: Hashable, Sendable {
        public var id: String
        public var projectID: String
        public var title: String
        /// The runtime's status word, verbatim. A completed run never means a closed ticket.
        public var status: String
        public var updatedAt: Date?
        public var revision: Int?

        public init(
            id: String, projectID: String, title: String, status: String, updatedAt: Date?, revision: Int? = nil
        ) {
            self.id = id
            self.projectID = projectID
            self.title = title
            self.status = status
            self.updatedAt = updatedAt
            self.revision = revision
        }
    }

    public struct Project: Hashable, Sendable {
        public var id: String
        public var title: String
        /// The linked vault hub note (associations.json), if any.
        public var hubPath: String?
        public var hubModified: Date?
        /// Board lanes and their ticket counts, verbatim lane names.
        public var readyCount: Int?
        public var inProgressCount: Int?

        public init(
            id: String, title: String, hubPath: String? = nil, hubModified: Date? = nil, readyCount: Int? = nil,
            inProgressCount: Int? = nil
        ) {
            self.id = id
            self.title = title
            self.hubPath = hubPath
            self.hubModified = hubModified
            self.readyCount = readyCount
            self.inProgressCount = inProgressCount
        }
    }

    /// The runtime's own health, from `lu health --json`.
    public struct RuntimeHealth: Hashable, Sendable {
        public var ok: Bool
        public var detail: String

        public init(ok: Bool, detail: String) {
            self.ok = ok
            self.detail = detail
        }
    }

    public struct Loop: Hashable, Sendable {
        public var id: String
        public var source: SentinelLoopSource
        public var title: String
        public var due: Date?

        public init(id: String, source: SentinelLoopSource, title: String, due: Date?) {
            self.id = id
            self.source = source
            self.title = title
            self.due = due
        }
    }

    public struct Session: Hashable, Sendable {
        public var id: String
        public var title: String
        /// When the session started waiting for the person; nil when it is not waiting.
        public var attentionSince: Date?

        public init(id: String, title: String, attentionSince: Date?) {
            self.id = id
            self.title = title
            self.attentionSince = attentionSince
        }
    }

    public struct PendingChange: Hashable, Sendable {
        public var id: String
        public var path: String
        public var proposedAt: Date

        public init(id: String, path: String, proposedAt: Date) {
            self.id = id
            self.path = path
            self.proposedAt = proposedAt
        }
    }

    public var now: Date
    public var calendar: Calendar
    public var sources: [SentinelArea: SourceState]
    public var dailyNote: DailyNote?
    public var inboxNotes: [Note]
    public var recentDailyNotes: [DailyText]
    public var events: [Event]
    public var tickets: [Ticket]
    public var projects: [Project]
    public var runtimeHealth: RuntimeHealth?
    public var loops: [Loop]
    public var sessions: [Session]
    public var pendingChanges: [PendingChange]

    public init(
        now: Date, calendar: Calendar = .current, sources: [SentinelArea: SourceState] = [:],
        dailyNote: DailyNote? = nil, inboxNotes: [Note] = [], recentDailyNotes: [DailyText] = [],
        events: [Event] = [], tickets: [Ticket] = [], projects: [Project] = [], runtimeHealth: RuntimeHealth? = nil,
        loops: [Loop] = [], sessions: [Session] = [], pendingChanges: [PendingChange] = []
    ) {
        self.now = now
        self.calendar = calendar
        self.sources = sources
        self.dailyNote = dailyNote
        self.inboxNotes = inboxNotes
        self.recentDailyNotes = recentDailyNotes
        self.events = events
        self.tickets = tickets
        self.projects = projects
        self.runtimeHealth = runtimeHealth
        self.loops = loops
        self.sessions = sessions
        self.pendingChanges = pendingChanges
    }

    /// True only when the area's source was read. A missing entry means it was not read.
    public func isAvailable(_ area: SentinelArea) -> Bool { sources[area] == .available }
}

/// Where an open loop lives: the app's local task list or Reminders. Mail is never a Sentinel source.
public enum SentinelLoopSource: String, Sendable {
    case task, reminder
}

/// One deterministic check. Pure: the same snapshot and tuning give the same candidates.
public protocol SentinelDetector: Sendable {
    var id: String { get }
    var area: SentinelArea { get }
    /// Every area the detector reads; it runs when any of them was read. Defaults to `area`.
    var areas: [SentinelArea] { get }
    func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate]
}

extension SentinelDetector {
    public var areas: [SentinelArea] { [area] }
}

/// How strict each detector is, raised by "Not a hole" feedback and lowered by "Useful" (`SentinelFeedback`).
/// Detectors multiply their day or hour thresholds by `factor(for:)`.
public struct SentinelTuning: Codable, Equatable, Sendable {
    /// Detector id → level 0 (default) … `maxLevel`.
    public var levels: [String: Int]
    public static let maxLevel = 3

    public init(levels: [String: Int] = [:]) { self.levels = levels }

    public func level(for detector: String) -> Int { min(max(levels[detector] ?? 0, 0), Self.maxLevel) }

    /// 1, 1.5, 2 or 3.
    public func factor(for detector: String) -> Double { [1, 1.5, 2, 3][level(for: detector)] }
}
