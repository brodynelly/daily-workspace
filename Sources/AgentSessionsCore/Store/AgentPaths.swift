import Foundation

/// Every path this system reads or writes, derived from one home directory so tests can use a temp one.
public struct AgentPaths: Sendable {
    public let home: URL
    /// Owned by `agentctl`: the database, its WAL and the spool.
    public let stateDirectory: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, stateDirectory: URL? = nil) {
        self.home = home
        self.stateDirectory =
            stateDirectory ?? home.appendingPathComponent(".local/state/agent-sessions", isDirectory: true)
    }

    /// Honors `AGENT_SESSIONS_STATE_DIR` (tests and rebuild checks) when it is an absolute path.
    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment)
        -> AgentPaths
    {
        if let override = environment["AGENT_SESSIONS_STATE_DIR"], override.hasPrefix("/") {
            return AgentPaths(stateDirectory: URL(fileURLWithPath: override, isDirectory: true))
        }
        return AgentPaths()
    }

    public var database: URL { stateDirectory.appendingPathComponent("agents.sqlite") }
    public var spool: URL { stateDirectory.appendingPathComponent("spool", isDirectory: true) }

    public var claudeRegistry: URL { home.appendingPathComponent(".claude/sessions", isDirectory: true) }
    public var claudeProjects: URL { home.appendingPathComponent(".claude/projects", isDirectory: true) }
    public var claudeSettings: URL { home.appendingPathComponent(".claude/settings.json") }
    public var codexSessions: URL { home.appendingPathComponent(".codex/sessions", isDirectory: true) }
    public var codexArchived: URL { home.appendingPathComponent(".codex/archived_sessions", isDirectory: true) }
    public var codexHooks: URL { home.appendingPathComponent(".codex/hooks.json") }
    public var piSessions: URL { home.appendingPathComponent(".pi/agent/sessions", isDirectory: true) }
    public var ompSessions: URL { home.appendingPathComponent(".omp/agent/sessions", isDirectory: true) }
    public var openCodeDatabase: URL { home.appendingPathComponent(".local/share/opencode/opencode.db") }
    public var openCodePlugins: URL { home.appendingPathComponent(".config/opencode/plugins", isDirectory: true) }
    public var piExtensions: URL { home.appendingPathComponent(".pi/agent/extensions", isDirectory: true) }
}

/// The Darwin notification posted after every committed write, so readers refresh without polling.
public enum AgentSessionsSignal {
    public static let name = "app.dailyworkspace.agent-sessions.changed"
}
