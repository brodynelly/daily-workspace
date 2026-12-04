import Foundation

/// Whether each agent reports to this system, so a silent agent is never mistaken for an idle one.
public enum CoverageState: String, Codable, Sendable {
    /// Events arrived within the last week.
    case reporting
    /// The hook or adapter is installed but nothing has arrived yet.
    case silent
    /// Codex hooks are installed but Codex has not run them: approve them in Codex's `/hooks`.
    case awaitingApproval = "awaiting-approval"
    /// No hook or adapter installed; usage is still read from logs.
    case notInstalled = "not-installed"
}

public struct AgentCoverage: Equatable, Codable, Sendable {
    public var agent: AgentKind
    public var state: CoverageState
    public var installed: Bool
    public var lastEventMs: Int64?
    public var logFiles: Int
    public var liveSessions: Int
    public var note: String?
}

/// Reads agent configs only to look for this system's own marker; never prints or stores their content.
public enum Coverage {
    public static let hookMarker = "agentctl hook"
    public static let adapterMarker = "agent-sessions"

    public static func installed(_ agent: AgentKind, paths: AgentPaths) -> Bool {
        switch agent {
        case .claude:
            contains(paths.claudeSettings, "\(hookMarker) claude")
                || contains(paths.claudeSettings, "\"agent-sessions@")
        case .codex: contains(paths.codexHooks, "\(hookMarker) codex")
        case .opencode: exists(paths.openCodePlugins.appendingPathComponent("agent-sessions.ts"))
        case .pi: exists(paths.piExtensions.appendingPathComponent("agent-sessions.ts"))
        case .omp: exists(paths.home.appendingPathComponent(".omp/agent/extensions/agent-sessions.ts"))
        }
    }

    public static func report(
        paths: AgentPaths, reader: AgentStoreReader?, liveSessions: [AgentKind: Int], now: Int64
    ) -> [AgentCoverage] {
        let beats = (try? reader?.heartbeats()) ?? []
        let logs = (try? reader?.logCoverage()) ?? [:]
        return AgentKind.allCases.map { agent in
            let last = beats.filter { $0.agent == agent }.compactMap(\.lastEventMs).max()
            let isInstalled = installed(agent, paths: paths)
            let state: CoverageState
            var note: String?
            if let last, now - last <= 7 * 86_400_000 {
                state = .reporting
            } else if !isInstalled {
                state = .notInstalled
                note = agent == .claude ? "live state still comes from Claude's own session registry" : nil
            } else if agent == .codex {
                state = .awaitingApproval
                note = "approve the agentctl hooks in Codex with /hooks"
            } else {
                state = .silent
            }
            return AgentCoverage(
                agent: agent, state: state, installed: isInstalled, lastEventMs: last,
                logFiles: logs[agent]?.files ?? 0,
                liveSessions: liveSessions[agent] ?? 0, note: note)
        }
    }

    static func contains(_ url: URL, _ marker: String) -> Bool {
        guard let identity = FileIdentity.of(path: url.resolvingSymlinksInPath().path), identity.size < 4 << 20,
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return false }
        return text.contains(marker)
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
