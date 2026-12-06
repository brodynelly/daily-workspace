import CryptoKit
import Foundation

// The Sentinel: the manager's background hole-hunt (ADR 0107/0108 in Luuna, docs/SENTINEL.md). Deterministic
// detectors read adapter snapshots and propose candidate holes; a read-only model pass only judges which of them
// matter. Everything a person sees (titles, statuses, paths, dates) comes from the candidate, never from model text.

/// Why a sweep starts. Triggers (`SentinelTriggers`) report one; the scheduler debounces them.
public enum SentinelSweepReason: String, Codable, Sendable {
    case clock, vaultChanged, luunaChanged, calendarChanged, hunt, manual
}

/// Where a hole was found.
public enum SentinelArea: String, Codable, CaseIterable, Sendable {
    case dailyNote, inbox, calendar, runtime, luuna, projects, commitments, tasks, reminders, agentSessions, reviewQueue
}

public enum SentinelSeverity: String, Codable, CaseIterable, Comparable, Sendable {
    case low, medium, high

    private var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// A record a finding points at. Every finding cites at least one.
public struct SentinelEvidence: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case notePath, ticketID, projectID, eventID, taskID, reminderID, sessionID, changeID
    }

    public var kind: Kind
    /// A vault-relative path or a record id, exactly as its adapter gave it.
    public var id: String

    public init(kind: Kind, id: String) {
        self.kind = kind
        self.id = id
    }
}

/// A possible hole, produced by a detector from adapter data alone.
public struct SentinelCandidate: Codable, Hashable, Sendable {
    /// The detector's stable id, such as `inbox.stale`.
    public var detector: String
    public var area: SentinelArea
    /// One line written by the detector from adapter values (never by the model).
    public var title: String
    public var evidence: [SentinelEvidence]
    public var severity: SentinelSeverity
    /// Changes when the underlying state changes (a note's modification time, a ticket's status and revision), so a
    /// dismissed hole comes back only when something about it moved.
    public var stateKey: String

    public init(
        detector: String, area: SentinelArea, title: String, evidence: [SentinelEvidence],
        severity: SentinelSeverity, stateKey: String = ""
    ) {
        self.detector = detector
        self.area = area
        self.title = title
        self.evidence = evidence
        self.severity = severity
        self.stateKey = stateKey
    }

    /// The same hole across sweeps: detector plus the records it cites. A hunt finding also adds its title, because
    /// the model can find two different holes in the same note.
    public var identity: String {
        let cited = evidence.map { "\($0.kind.rawValue):\($0.id)" }.sorted()
        let problem = detector == SentinelPrompts.huntDetector ? [title.lowercased()] : []
        return Self.hash([detector] + cited + problem)
    }

    /// The hole in its current state.
    public var fingerprint: String { Self.hash([identity, stateKey]) }

    /// A candidate that cites nothing is never shown (AGENTS.md: claims cite a record id or path).
    public var isCited: Bool { evidence.contains { !$0.id.isEmpty } }

    static func hash(_ parts: [String]) -> String {
        let data = Data(parts.joined(separator: "\u{1F}").utf8)
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// What the model said about a candidate. Advisory text only; the app shows it labelled as the model's.
public struct SentinelTriage: Codable, Hashable, Sendable {
    public var keep: Bool
    public var severity: SentinelSeverity
    /// One sentence on why it matters.
    public var why: String
    /// One suggested next step.
    public var nextStep: String
    public var model: String

    public init(keep: Bool, severity: SentinelSeverity, why: String, nextStep: String, model: String) {
        self.keep = keep
        self.severity = severity
        self.why = why
        self.nextStep = nextStep
        self.model = model
    }
}

public enum SentinelFindingStatus: Codable, Hashable, Sendable {
    /// Waiting for the person.
    case open
    /// The person marked it useful.
    case useful
    /// The person said it is not a hole.
    case notAHole
    /// Hidden until a time.
    case snoozed(until: Date)
    /// The detector no longer sees it.
    case resolved
}

public struct SentinelFinding: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var candidate: SentinelCandidate
    public var triage: SentinelTriage?
    public var status: SentinelFindingStatus
    public var createdAt: Date
    public var updatedAt: Date
    /// When it went out in a digest; nil until then.
    public var deliveredAt: Date?

    public init(
        id: UUID = UUID(), candidate: SentinelCandidate, triage: SentinelTriage? = nil,
        status: SentinelFindingStatus = .open, createdAt: Date, updatedAt: Date? = nil, deliveredAt: Date? = nil
    ) {
        self.id = id
        self.candidate = candidate
        self.triage = triage
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deliveredAt = deliveredAt
    }

    /// Shown on Today and in the digest at `date`.
    public func isVisible(at date: Date) -> Bool {
        switch status {
        case .open: true
        case .snoozed(let until): until <= date
        case .useful, .notAHole, .resolved: false
        }
    }
}
