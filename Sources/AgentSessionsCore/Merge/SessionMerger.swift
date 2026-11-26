import Foundation

/// What the UI shows for a session. Distinct from `SessionState` because liveness and staleness are
/// decided here, at read time, never stored.
public enum LiveState: String, Codable, Sendable {
    case running, attention, idle
    /// Ended by the agent, or its process is gone.
    case ended
    /// Reported running but nothing has been heard for a long time.
    case stale
    /// Known only from its log: recent activity, but no live status reported.
    case inactive
    case unknown
}

/// A terminal window and the processes in front in it, from Kitty's `ls`.
public struct TerminalWindow: Equatable, Sendable {
    public var surface: Surface
    public var windowID: UInt64
    public var foregroundPIDs: [Int32]
    /// The window has keyboard focus inside its terminal (its OS window and tab are focused too).
    public var focused: Bool

    public init(surface: Surface, windowID: UInt64, foregroundPIDs: [Int32], focused: Bool = false) {
        self.surface = surface
        self.windowID = windowID
        self.foregroundPIDs = foregroundPIDs
        self.focused = focused
    }
}

/// How to reach a session. `ambiguous` means several sessions share one process, so the window
/// the process is in may not be this session's.
public struct SessionLocation: Equatable, Codable, Sendable {
    public var kittyWindowID: UInt64?
    public var rexBlock: String?
    public var tmuxPane: String?
    public var bundleID: String?
    public var ambiguous = false
    /// The matched Kitty window has keyboard focus inside Kitty.
    public var kittyFocused = false

    public init() {}
}

public struct MergedSession: Equatable, Identifiable, Codable, Sendable {
    public var id: String { "\(agent.rawValue):\(sessionID)" }
    public var agent: AgentKind
    public var sessionID: String
    public var state: LiveState
    public var reason: String?
    public var nativeState: String?
    public var surface: Surface
    public var location: SessionLocation
    public var cwd: String?
    public var model: String?
    public var origin: String?
    public var pid: Int32?
    public var startedMs: Int64?
    public var lastActivityMs: Int64
    /// Where the state came from: "registry", "hook", "adapter" or "log".
    public var stateSource: String
    /// Display only (Claude's session name); never stored.
    public var title: String?

    public init(
        agent: AgentKind, sessionID: String, state: LiveState, reason: String?, nativeState: String?,
        surface: Surface, location: SessionLocation, cwd: String?, model: String?, origin: String?, pid: Int32?,
        startedMs: Int64?, lastActivityMs: Int64, stateSource: String, title: String?
    ) {
        self.agent = agent
        self.sessionID = sessionID
        self.state = state
        self.reason = reason
        self.nativeState = nativeState
        self.surface = surface
        self.location = location
        self.cwd = cwd
        self.model = model
        self.origin = origin
        self.pid = pid
        self.startedMs = startedMs
        self.lastActivityMs = lastActivityMs
        self.stateSource = stateSource
        self.title = title
    }
}

/// Combines stored sessions, Claude's live registry, process liveness and terminal windows into one
/// list. A pure function: every input is passed in, so the decision table is tested without processes.
public struct SessionMerger {
    public var now: Int64
    /// A running session with no news for this long shows as stale.
    public var staleAfterMs: Int64 = 30 * 60_000
    /// Log-only sessions with activity this recent show as inactive; older ones are left out.
    public var recentWindowMs: Int64 = 2 * 3_600_000
    /// Ended sessions stay listed this long.
    public var endedWindowMs: Int64 = 15 * 60_000

    public init(now: Int64) { self.now = now }

    public func merge(
        stored: [StoredSession], registry: [ClaudeRegistryEntry], terminals: [TerminalWindow],
        processes: ProcessLiveness
    ) -> [MergedSession] {
        var byKey: [String: StoredSession] = [:]
        for session in stored { byKey["\(session.agent.rawValue):\(session.sessionID)"] = session }
        var result: [MergedSession] = []
        var covered: Set<String> = []
        for entry in registry {
            let key = "claude:\(entry.sessionID)"
            guard !covered.contains(key) else { continue }
            covered.insert(key)
            result.append(fromRegistry(entry, stored: byKey[key], terminals: terminals, processes: processes))
        }
        for session in stored where !covered.contains("\(session.agent.rawValue):\(session.sessionID)") {
            if let merged = fromStore(session, terminals: terminals, processes: processes) { result.append(merged) }
        }
        return result.filter(isWorthShowing).sorted(by: Self.order)
    }

    private func isWorthShowing(_ session: MergedSession) -> Bool {
        switch session.state {
        case .ended: now - session.lastActivityMs <= endedWindowMs
        case .inactive, .unknown: now - session.lastActivityMs <= recentWindowMs
        default: true
        }
    }

    static func order(_ lhs: MergedSession, _ rhs: MergedSession) -> Bool {
        let rank: [LiveState: Int] = [
            .attention: 0, .running: 1, .idle: 2, .stale: 3, .inactive: 4, .unknown: 5, .ended: 6,
        ]
        let left = rank[lhs.state] ?? 9
        let right = rank[rhs.state] ?? 9
        return left != right ? left < right : lhs.lastActivityMs > rhs.lastActivityMs
    }

    private func fromRegistry(
        _ entry: ClaudeRegistryEntry, stored: StoredSession?, terminals: [TerminalWindow],
        processes: ProcessLiveness
    ) -> MergedSession {
        let alive =
            entry.processStartMicros.map { processes.isAlive(pid: entry.pid, startMicros: $0) }
            ?? (processes.snapshot(pid: entry.pid) != nil)
        let registryAt = (entry.statusUpdatedMs ?? entry.updatedMs ?? 0) * 1000
        var state: LiveState
        var reason = entry.waitingFor
        var source = "registry"
        switch entry.state {
        case .running: state = .running
        case .attention: state = .attention
        case .idle: state = .idle
        default: state = .unknown
        }
        // A hook is more precise than the registry when it is newer (for example a permission prompt).
        if let stored, stored.stateAtMicros > registryAt, stored.stateSource == "hook",
            let hookState = Self.live(stored.state)
        {
            state = hookState
            reason = stored.reason
            source = "hook"
        }
        if !alive { state = .ended }
        var location = stored.map { Self.location(from: $0.location) } ?? SessionLocation()
        var surface = entry.surface != .unknown ? entry.surface : (stored?.surface ?? .unknown)
        if let window = terminals.first(where: { $0.foregroundPIDs.contains(entry.pid) }) {
            location.kittyWindowID = window.windowID
            location.kittyFocused = window.focused
            surface = window.surface
        } else if surface == .unknown {
            // A CLI session outside Kitty runs in some other terminal (Rex, Terminal, tmux).
            surface = Self.surface(from: location, fallback: entry.entrypoint == "cli" ? .terminal : nil)
        }
        let activity = max(entry.statusUpdatedMs ?? 0, entry.updatedMs ?? 0, stored?.updatedMs ?? 0)
        return MergedSession(
            agent: .claude, sessionID: entry.sessionID, state: state, reason: state == .attention ? reason : nil,
            nativeState: entry.status, surface: surface, location: location, cwd: entry.cwd ?? stored?.cwd,
            model: stored?.model, origin: entry.entrypoint ?? stored?.origin, pid: entry.pid,
            startedMs: stored?.startedMs ?? entry.processStartMicros.map { $0 / 1000 }, lastActivityMs: activity,
            stateSource: alive ? source : "registry", title: entry.name)
    }

    private func fromStore(
        _ session: StoredSession, terminals: [TerminalWindow], processes: ProcessLiveness
    ) -> MergedSession? {
        let reported = session.stateSource == "hook" || session.stateSource == "adapter"
        var state: LiveState = reported ? (Self.live(session.state) ?? .unknown) : .inactive
        let stateAtMs = session.stateAtMicros / 1000
        if reported, state != .ended, let pid = session.hostPID, let start = session.hostStartMicros {
            if session.hostExitedMs != nil || !processes.isAlive(pid: pid, startMicros: start) {
                state = .ended
            } else if state == .running, now - stateAtMs > staleAfterMs {
                state = .stale
            }
        } else if reported, state == .running, now - stateAtMs > staleAfterMs {
            state = .stale
        }
        var location = Self.location(from: session.location)
        var surface = session.surface ?? .unknown
        let oneSession = session.hostCardinality != .many
        if let pid = session.hostPID, oneSession,
            let window = terminals.first(where: { $0.foregroundPIDs.contains(pid) })
        {
            location.kittyWindowID = window.windowID
            location.kittyFocused = window.focused
            surface = window.surface
        } else if surface == .unknown {
            surface = Self.surface(from: location, fallback: nil)
        }
        location.ambiguous = !oneSession && (location.kittyWindowID != nil || location.rexBlock != nil)
        return MergedSession(
            agent: session.agent, sessionID: session.sessionID, state: state,
            reason: state == .attention ? session.reason : nil, nativeState: session.nativeState, surface: surface,
            location: location, cwd: session.cwd, model: session.model, origin: session.origin,
            pid: oneSession ? session.hostPID : nil, startedMs: session.startedMs,
            lastActivityMs: max(session.updatedMs, stateAtMs), stateSource: session.stateSource ?? "log", title: nil)
    }

    static func live(_ state: SessionState) -> LiveState? {
        switch state {
        case .running: .running
        case .attention: .attention
        case .idle: .idle
        case .ended: .ended
        case .unknown: nil
        }
    }

    /// Location from the allowlisted environment a hook or adapter captured.
    static func location(from environment: [String: String]) -> SessionLocation {
        var location = SessionLocation()
        location.kittyWindowID = environment["KITTY_WINDOW_ID"].flatMap(UInt64.init)
        location.rexBlock = environment["REX_BLOCK"]
        location.tmuxPane = environment["TMUX_PANE"]
        location.bundleID = environment["__CFBundleIdentifier"]
        return location
    }

    static func surface(from location: SessionLocation, fallback: Surface?) -> Surface {
        if location.rexBlock != nil { return .rex }
        if location.kittyWindowID != nil { return .kitty }
        if location.tmuxPane != nil { return .tmux }
        switch location.bundleID {
        case "com.anthropic.claudefordesktop": return .claudeDesktop
        case "com.openai.codex": return .codexDesktop
        default: return fallback ?? .unknown
        }
    }
}
