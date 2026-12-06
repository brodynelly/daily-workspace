import Foundation

extension WorkspaceDirectory {
    /// The Sentinel's findings, feedback tuning and daily token count. Holds titles and paths, never note text.
    public var sentinelURL: URL { agentFolder.appendingPathComponent("sentinel.json") }
}

/// What the person said about a finding.
public enum SentinelFeedback: String, Codable, Sendable {
    case useful, notAHole
}

/// The Sentinel's durable state: every finding, how strict each detector is, and when it last swept, delivered and
/// hunted. Pure; `SentinelLedgerStore` saves it.
public struct SentinelLedger: Codable, Equatable, Sendable {
    public var findings: [SentinelFinding]
    public var tuning: SentinelTuning
    /// "Not a hole" answers per detector since its level last changed; two raise the level by one.
    public var dismissals: [String: Int]
    public var lastSweepAt: Date?
    public var lastDigestAt: Date?
    public var lastHuntAt: Date?
    /// Model tokens used on `tokenDay` (a `yyyy-MM-dd` local day).
    public var tokenDay: String?
    public var tokensUsed: Int
    /// The vault the note-citing findings came from (its standardized root path).
    public var vaultKey: String?

    /// Findings no longer open are kept up to this many, newest first, so dismissals stay remembered.
    public static let maxClosedFindings = 500
    public static let dismissalsPerLevel = 2

    public init(
        findings: [SentinelFinding] = [], tuning: SentinelTuning = SentinelTuning(), dismissals: [String: Int] = [:],
        lastSweepAt: Date? = nil, lastDigestAt: Date? = nil, lastHuntAt: Date? = nil, tokenDay: String? = nil,
        tokensUsed: Int = 0
    ) {
        self.findings = findings
        self.tuning = tuning
        self.dismissals = dismissals
        self.lastSweepAt = lastSweepAt
        self.lastDigestAt = lastDigestAt
        self.lastHuntAt = lastHuntAt
        self.tokenDay = tokenDay
        self.tokensUsed = tokensUsed
    }

    // MARK: Sweeps

    /// Findings that cite notes belong to one vault: when another vault is selected, drop them so neither they nor
    /// the person's answers about them carry over. Detector tuning stays. Nil (no vault) changes nothing.
    public mutating func useVault(_ key: String?) {
        guard let key, key != vaultKey else { return }
        if vaultKey != nil {
            findings.removeAll { $0.candidate.evidence.contains { $0.kind == .notePath } }
        }
        vaultKey = key
    }

    /// Fold one sweep's candidates in. Returns the candidates the model has not judged yet: new holes, open holes
    /// without a verdict or whose state changed, resolved holes that came back, and holes the person closed whose
    /// state has since changed (they reopen). An open finding whose detector checked its area
    /// and no longer reports it is resolved; areas that were not read leave their findings alone.
    @discardableResult
    public mutating func merge(
        _ candidates: [SentinelCandidate], checkedAreas: Set<SentinelArea>, now: Date
    ) -> [SentinelCandidate] {
        var toTriage: [SentinelCandidate] = []
        var seen = Set<String>()
        for candidate in candidates where candidate.isCited {
            guard seen.insert(candidate.identity).inserted else { continue }
            guard let index = findings.lastIndex(where: { $0.candidate.identity == candidate.identity }) else {
                findings.append(SentinelFinding(candidate: candidate, createdAt: now))
                toTriage.append(candidate)
                continue
            }
            updateExisting(candidate, at: index, now: now, toTriage: &toTriage)
        }
        for index in findings.indices where findings[index].status.isActive {
            let finding = findings[index]
            // Hunt findings come from the model, not a detector, so only the person closes them.
            guard finding.candidate.detector != SentinelPrompts.huntDetector else { continue }
            if checkedAreas.contains(finding.candidate.area), !seen.contains(finding.candidate.identity) {
                findings[index].status = .resolved
                findings[index].updatedAt = now
            }
        }
        lastSweepAt = now
        prune()
        return toTriage
    }

    private mutating func updateExisting(
        _ candidate: SentinelCandidate, at index: Int, now: Date, toTriage: inout [SentinelCandidate]
    ) {
        let existing = findings[index]
        let changed = existing.candidate.stateKey != candidate.stateKey
        switch existing.status {
        case .open, .snoozed:
            findings[index].candidate = candidate
            if changed {
                // The hole changed (it got worse, say): the old verdict no longer applies, so judge it again.
                findings[index].updatedAt = now
                findings[index].triage = nil
            }
            // Never judged (no key, the token cap, a failed request): try again now.
            if findings[index].triage == nil { toTriage.append(candidate) }
        case .resolved:
            // The Sentinel closed it when it went away; it is back, so it is open again.
            findings[index] = SentinelFinding(candidate: candidate, createdAt: now)
            toTriage.append(candidate)
        case .useful, .notAHole:
            guard changed else { return }
            findings[index] = SentinelFinding(candidate: candidate, createdAt: now)
            toTriage.append(candidate)
        }
    }

    /// Add the daily hunt's verified findings, skipping any hole already recorded. Returns how many were added.
    @discardableResult
    public mutating func addHunt(_ results: [(SentinelCandidate, SentinelTriage)], now: Date) -> Int {
        var added = 0
        for (candidate, triage) in results where candidate.isCited {
            guard !findings.contains(where: { $0.candidate.identity == candidate.identity }) else { continue }
            findings.append(SentinelFinding(candidate: candidate, triage: triage, createdAt: now))
            added += 1
        }
        lastHuntAt = now
        prune()
        return added
    }

    /// Attach the model's judgement, keyed by candidate fingerprint. A finding the model drops stays stored (so it is
    /// not judged again) but is not shown.
    public mutating func applyTriage(_ triage: [String: SentinelTriage], now: Date) {
        for index in findings.indices {
            guard let verdict = triage[findings[index].candidate.fingerprint] else { continue }
            findings[index].triage = verdict
            findings[index].updatedAt = now
        }
    }

    // MARK: The person

    public mutating func record(_ feedback: SentinelFeedback, for id: UUID, now: Date) {
        guard let index = findings.firstIndex(where: { $0.id == id }) else { return }
        let detector = findings[index].candidate.detector
        findings[index].updatedAt = now
        switch feedback {
        case .useful:
            findings[index].status = .useful
            dismissals[detector] = 0
            tuning.levels[detector] = max(tuning.level(for: detector) - 1, 0)
        case .notAHole:
            findings[index].status = .notAHole
            let count = (dismissals[detector] ?? 0) + 1
            if count >= Self.dismissalsPerLevel {
                tuning.levels[detector] = min(tuning.level(for: detector) + 1, SentinelTuning.maxLevel)
                dismissals[detector] = 0
            } else {
                dismissals[detector] = count
            }
        }
        prune()
    }

    public mutating func snooze(_ id: UUID, until: Date, now: Date) {
        guard let index = findings.firstIndex(where: { $0.id == id }) else { return }
        findings[index].status = .snoozed(until: until)
        findings[index].deliveredAt = nil
        findings[index].updatedAt = now
    }

    // MARK: Delivery

    /// Findings to show now, most severe first, then newest.
    public func visible(at date: Date) -> [SentinelFinding] {
        findings.filter { $0.isVisible(at: date) && ($0.triage?.keep ?? true) }
            .sorted { lhs, rhs in
                lhs.effectiveSeverity == rhs.effectiveSeverity
                    ? lhs.createdAt > rhs.createdAt : lhs.effectiveSeverity > rhs.effectiveSeverity
            }
    }

    /// Visible findings not yet delivered in a digest.
    public func undelivered(at date: Date) -> [SentinelFinding] {
        visible(at: date).filter { $0.deliveredAt == nil }
    }

    public mutating func markDelivered(_ ids: [UUID], digestAt: Date) {
        let wanted = Set(ids)
        for index in findings.indices where wanted.contains(findings[index].id) {
            findings[index].deliveredAt = digestAt
        }
        lastDigestAt = digestAt
    }

    // MARK: Budget

    public func tokensUsed(on date: Date, calendar: Calendar) -> Int {
        tokenDay == Self.dayKey(date, calendar: calendar) ? tokensUsed : 0
    }

    public mutating func addTokens(_ count: Int, at date: Date, calendar: Calendar) {
        let day = Self.dayKey(date, calendar: calendar)
        if tokenDay != day {
            tokenDay = day
            tokensUsed = 0
        }
        tokensUsed += max(count, 0)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private mutating func prune() {
        let closed = findings.filter { !$0.status.isActive }
        guard closed.count > Self.maxClosedFindings else { return }
        let keep = Set(closed.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.maxClosedFindings).map(\.id))
        findings.removeAll { !$0.status.isActive && !keep.contains($0.id) }
    }
}

extension SentinelFindingStatus {
    /// Open or snoozed: still the person's to look at.
    public var isActive: Bool {
        switch self {
        case .open, .snoozed: true
        case .useful, .notAHole, .resolved: false
        }
    }
}

extension SentinelFinding {
    /// The model's severity when it judged the finding, else the detector's.
    public var effectiveSeverity: SentinelSeverity { triage?.severity ?? candidate.severity }
}

/// `sentinel.json`, written atomically with mode 0600. An unreadable file is moved aside, never overwritten.
public struct SentinelLedgerStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> SentinelLedger {
        guard let data = try PrivateFile.read(url) else { return SentinelLedger() }
        do {
            return try PrivateFile.decoder().decode(Stored.self, from: data).ledger
        } catch {
            try PrivateFile.moveAside(url)
            throw error
        }
    }

    public func save(_ ledger: SentinelLedger) throws {
        try PrivateFile.write(try PrivateFile.encoder().encode(Stored(version: 1, ledger: ledger)), to: url)
    }

    private struct Stored: Codable {
        let version: Int
        let ledger: SentinelLedger
    }
}
