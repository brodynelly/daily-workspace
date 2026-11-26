import Foundation

/// How the store looked when a snapshot was taken. The app shows each case distinctly.
public enum AgentStoreStatus: Equatable, Sendable {
    case available
    case uninitialized
    case unsupported(String)
    case unsafe(String)
    case failed(String)

    init(_ error: Error) {
        switch error as? AgentStoreReadError {
        case .uninitialized: self = .uninitialized
        case .unsupported(let detail): self = .unsupported(detail)
        case .unsafe(let detail): self = .unsafe(detail)
        case .failed(let detail): self = .failed(detail)
        case nil: self = .failed(String(describing: error))
        }
    }
}

/// Usage of one session, for its row.
public struct SessionUsage: Equatable, Codable, Sendable {
    public var tokens: TokenUsage
    public var knownUSD: Double
    public var hasEstimate: Bool
    public var unpricedResponses: Int
}

/// Everything the Agents view needs, read in one pass: the merged live sessions, each one's usage,
/// and the store's status. Claude sessions still appear from the registry when the store is missing.
public struct AgentSessionsSnapshot: Equatable, Sendable {
    public var sessions: [MergedSession]
    public var usage: [String: SessionUsage]
    public var storeStatus: AgentStoreStatus
    public var kittyAvailable: Bool
    public var takenMs: Int64

    public init(
        sessions: [MergedSession], usage: [String: SessionUsage], storeStatus: AgentStoreStatus,
        kittyAvailable: Bool, takenMs: Int64
    ) {
        self.sessions = sessions
        self.usage = usage
        self.storeStatus = storeStatus
        self.kittyAvailable = kittyAvailable
        self.takenMs = takenMs
    }

    /// - Parameter includeUsage: false skips per-session usage (the background attention check needs
    ///   only states, and stays a few milliseconds).
    public static func load(
        paths: AgentPaths, processes: ProcessLiveness = SystemProcesses(), terminals: [TerminalWindow]?,
        now: Int64 = Clock.nowMilliseconds(), lookbackMs: Int64 = 24 * 3_600_000, includeUsage: Bool = true
    ) -> AgentSessionsSnapshot {
        let registry = ClaudeRegistry.read(directory: paths.claudeRegistry)
        var stored: [StoredSession] = []
        var status = AgentStoreStatus.available
        var reader: AgentStoreReader?
        do {
            let opened = try AgentStoreReader(paths: paths)
            stored = try opened.sessions(updatedSince: now - lookbackMs)
            reader = opened
        } catch {
            status = AgentStoreStatus(error)
        }
        let merged = SessionMerger(now: now).merge(
            stored: stored, registry: registry, terminals: terminals ?? [], processes: processes)
        var usage: [String: SessionUsage] = [:]
        if let reader, includeUsage {
            for session in merged {
                guard let records = try? reader.usage(fromMs: 0, agent: session.agent, sessionID: session.sessionID),
                    !records.isEmpty
                else { continue }
                let summary = UsageSummary.build(records, fromMs: 0, toMs: now)
                usage[session.id] = SessionUsage(
                    tokens: summary.totals.tokens, knownUSD: summary.totals.knownUSD,
                    hasEstimate: summary.totals.estimatedUSD > 0, unpricedResponses: summary.totals.unpricedResponses)
            }
        }
        return AgentSessionsSnapshot(
            sessions: merged, usage: usage, storeStatus: status, kittyAvailable: terminals != nil, takenMs: now)
    }
}
