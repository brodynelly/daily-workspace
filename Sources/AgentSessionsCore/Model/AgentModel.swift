import Foundation

/// The coding agents this system tracks. Raw values are stored in the database and in adapter events.
public enum AgentKind: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case claude, codex, opencode, pi, omp

    public var label: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .pi: "Pi"
        case .omp: "omp"
        }
    }

    public var shortLabel: String {
        switch self {
        case .claude: "CC"
        case .codex: "Codex"
        case .opencode: "OC"
        case .pi: "Pi"
        case .omp: "omp"
        }
    }
}

/// Normalized state. The agent's own word for it is kept separately as `nativeState`.
public enum SessionState: String, Codable, Sendable {
    case running, attention, idle, ended, unknown
}

/// Where a session runs, which decides how "Go to" reaches it.
public enum Surface: String, Codable, Sendable {
    case kitty, rex, tmux, terminal
    case claudeDesktop = "claude-desktop"
    case codexDesktop = "codex-desktop"
    case headless, unknown
}

/// Token counts split into classes that price differently. Agents report these differently
/// (Codex counts cached tokens inside input and reasoning inside output; Claude does not),
/// so every parser normalizes into this shape:
/// - `input`: uncached prompt tokens
/// - `cacheRead`: prompt tokens served from cache
/// - `cacheWriteShort` / `cacheWriteLong`: prompt tokens written to cache (Claude 5m/1h, OpenAI 30m/12h)
/// - `output`: generated tokens, reasoning included
/// - `reasoning`: the part of `output` spent on reasoning (informational, not added again)
public struct TokenUsage: Equatable, Codable, Sendable {
    public var input: Int64
    public var cacheRead: Int64
    public var cacheWriteShort: Int64
    public var cacheWriteLong: Int64
    public var output: Int64
    public var reasoning: Int64

    public init(
        input: Int64 = 0, cacheRead: Int64 = 0, cacheWriteShort: Int64 = 0, cacheWriteLong: Int64 = 0,
        output: Int64 = 0, reasoning: Int64 = 0
    ) {
        self.input = max(0, input)
        self.cacheRead = max(0, cacheRead)
        self.cacheWriteShort = max(0, cacheWriteShort)
        self.cacheWriteLong = max(0, cacheWriteLong)
        self.output = max(0, output)
        self.reasoning = max(0, min(reasoning, output))
    }

    /// Every token the request was billed for, each counted once.
    public var total: Int64 { input + cacheRead + cacheWriteShort + cacheWriteLong + output }

    /// The request's full prompt size, which decides long-context pricing tiers.
    public var promptTokens: Int64 { input + cacheRead + cacheWriteShort + cacheWriteLong }

    public var isEmpty: Bool { total == 0 }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input, cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheWriteShort: lhs.cacheWriteShort + rhs.cacheWriteShort,
            cacheWriteLong: lhs.cacheWriteLong + rhs.cacheWriteLong,
            output: lhs.output + rhs.output, reasoning: lhs.reasoning + rhs.reasoning)
    }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) { lhs = lhs + rhs }
}

/// Where a cost figure came from. Shown next to every dollar amount.
public enum CostSource: String, Codable, Sendable {
    /// The agent recorded the cost itself (Pi, omp, OpenCode).
    case agent
    /// Computed from `PriceTable` at API list prices.
    case estimated
    /// No price is known for this model.
    case unknown
}

/// One model response's usage. `responseKey` is unique per agent across every session, so a
/// response copied into a resumed or forked session is counted once.
public struct UsageRecord: Equatable, Sendable {
    public var agent: AgentKind
    public var responseKey: String
    public var sessionID: String
    public var isSidechain: Bool
    public var subagentID: String?
    public var provider: String?
    public var model: String
    public var timestampMs: Int64
    public var usage: TokenUsage
    public var speed: String?
    public var tier: String?
    public var reportedCostUSD: Double?

    public init(
        agent: AgentKind, responseKey: String, sessionID: String, isSidechain: Bool = false,
        subagentID: String? = nil, provider: String? = nil, model: String, timestampMs: Int64,
        usage: TokenUsage, speed: String? = nil, tier: String? = nil, reportedCostUSD: Double? = nil
    ) {
        self.agent = agent
        self.responseKey = responseKey
        self.sessionID = sessionID
        self.isSidechain = isSidechain
        self.subagentID = subagentID
        self.provider = provider
        self.model = model
        self.timestampMs = timestampMs
        self.usage = usage
        self.speed = speed
        self.tier = tier
        self.reportedCostUSD = reportedCostUSD
    }
}

/// A rate-limit window as last recorded by an agent (Codex `rate_limits`, omp `usage_history`).
public struct RateLimitSnapshot: Equatable, Sendable {
    public var agent: AgentKind
    public var limitID: String
    public var window: String
    public var observedMs: Int64
    public var usedFraction: Double?
    public var windowMinutes: Int64?
    public var resetsAtMs: Int64?
    public var plan: String?

    public init(
        agent: AgentKind, limitID: String, window: String, observedMs: Int64, usedFraction: Double?,
        windowMinutes: Int64?, resetsAtMs: Int64?, plan: String?
    ) {
        self.agent = agent
        self.limitID = limitID
        self.window = window
        self.observedMs = observedMs
        self.usedFraction = usedFraction
        self.windowMinutes = windowMinutes
        self.resetsAtMs = resetsAtMs
        self.plan = plan
    }
}

/// How sure we are that a process hosts exactly one session.
public enum HostCardinality: String, Codable, Sendable {
    /// The process is the session (Claude CLI, Pi, omp, a Codex TUI with its own server).
    case one
    /// A shared server hosts many sessions (Codex app-server daemon, OpenCode service);
    /// its exit ends them all but its liveness says nothing about any one of them.
    case many
}

/// The process that hosts a session. `startMicros` defeats pid reuse.
public struct HostIdentity: Equatable, Codable, Sendable {
    public var pid: Int32
    public var startMicros: Int64
    public var cardinality: HostCardinality
    public var executable: String?

    public init(pid: Int32, startMicros: Int64, cardinality: HostCardinality, executable: String? = nil) {
        self.pid = pid
        self.startMicros = startMicros
        self.cardinality = cardinality
        self.executable = executable
    }

    public var key: String { "\(pid):\(startMicros)" }
}

/// A change to one session, from a hook, adapter event or log. Nil fields leave stored values alone.
/// State changes apply only when `stateAtMicros` is at least the stored one, so out-of-order async
/// hooks can't move a session backwards.
public struct SessionPatch: Equatable, Codable, Sendable {
    public var agent: AgentKind
    public var sessionID: String
    public var host: HostIdentity?
    public var parentSessionID: String?
    public var surface: Surface?
    public var origin: String?
    public var cwd: String?
    public var transcriptPath: String?
    public var model: String?
    /// Context window in tokens, when the agent records it.
    public var contextWindow: Int64?
    public var state: SessionState?
    public var nativeState: String?
    public var reason: String?
    public var stateSource: String
    public var stateAtMicros: Int64
    public var startedMs: Int64?
    public var endReason: String?
    public var location: [String: String]?

    public init(agent: AgentKind, sessionID: String, stateSource: String, stateAtMicros: Int64) {
        self.agent = agent
        self.sessionID = sessionID
        self.stateSource = stateSource
        self.stateAtMicros = stateAtMicros
    }
}
