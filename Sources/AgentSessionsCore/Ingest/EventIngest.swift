import Darwin
import Foundation

/// What one hook or adapter event becomes. Only allowlisted identifiers survive into `patch`;
/// prompts, tool input, messages, titles and every other field are dropped at decode time.
public struct IngestOutcome: Equatable, Codable, Sendable {
    public var patch: SessionPatch
    public var event: String
    public var channel: String
    public var adapterVersion: String?
    /// A transcript to catch up after a turn ends (validated again before reading).
    public var catchUpTranscript: String?
    /// `PostToolUse`: fires on every tool call, and only matters as the end of a permission prompt
    /// or question. The writer applies it only while the session is in `attention`, so an ordinary
    /// tool call writes nothing and wakes no reader. Optional so older spool files still decode.
    public var resolvesAttentionOnly: Bool?
}

/// Process facts the ingest needs, injected so tests run without real processes.
public struct IngestEnvironment {
    public var variables: [String: String]
    public var parentPID: Int32
    public var ownStartMicros: Int64
    public var processes: ProcessLiveness
    public var claudeRegistry: () -> [ClaudeRegistryEntry]

    public init(
        variables: [String: String], parentPID: Int32, ownStartMicros: Int64, processes: ProcessLiveness,
        claudeRegistry: @escaping () -> [ClaudeRegistryEntry]
    ) {
        self.variables = variables
        self.parentPID = parentPID
        self.ownStartMicros = ownStartMicros
        self.processes = processes
        self.claudeRegistry = claudeRegistry
    }
}

public enum EventIngest {
    static let maxIDLength = 200
    static let maxPathLength = 4096

    // MARK: Hooks (Claude Code, Codex)

    /// Turns a Claude Code or Codex hook's stdin JSON into a session update.
    public static func hook(agent: AgentKind, input: Data, environment: IngestEnvironment) -> IngestOutcome? {
        guard agent == .claude || agent == .codex, let object = JSONValues.object(input),
            let event = identifier(object["hook_event_name"]), let sessionID = identifier(object["session_id"])
        else { return nil }
        var patch = SessionPatch(
            agent: agent, sessionID: sessionID, stateSource: "hook", stateAtMicros: environment.ownStartMicros)
        patch.cwd = path(object["cwd"])
        patch.transcriptPath = path(object["transcript_path"])
        patch.model = identifier(object["model"]) ?? identifier(JSONValues.dictionary(object["model"])?["id"])
        let transition = hookTransition(
            event: event, notification: identifier(object["notification_type"]), reason: identifier(object["reason"]))
        patch.state = transition.state
        patch.reason = transition.reason
        patch.nativeState = [event, identifier(object["source"]) ?? identifier(object["tool_name"])]
            .compactMap { $0 }.joined(separator: ":")
        if event == "SessionStart" { patch.startedMs = environment.ownStartMicros / 1000 }
        if transition.state == .ended { patch.endReason = identifier(object["reason"]) ?? "ended" }
        attachHost(&patch, agent: agent, environment: environment)
        let catchUp = ["Stop", "StopFailure", "SessionEnd", "Interrupt"].contains(event) ? patch.transcriptPath : nil
        return IngestOutcome(
            patch: patch, event: event, channel: "hook", adapterVersion: nil, catchUpTranscript: catchUp,
            resolvesAttentionOnly: event == "PostToolUse" ? true : nil)
    }

    struct Transition: Equatable {
        var state: SessionState?
        var reason: String?
    }

    private static let running = Transition(state: .running)
    private static let idle = Transition(state: .idle)
    private static let permission = Transition(state: .attention, reason: "permission")
    private static let question = Transition(state: .attention, reason: "question")
    private static let ended = Transition(state: .ended)

    /// Claude Code and Codex hook events. `idle_prompt` notifications are left out on purpose: they
    /// arrive about a minute late, and `Stop` already marks the turn idle.
    static let hookTransitions: [String: Transition] = [
        "SessionStart": idle, "UserPromptSubmit": running, "PreToolUse": running, "PostToolUse": running,
        "PermissionRequest": permission, "Elicitation": question,
        "Notification:permission_prompt": permission, "Notification:elicitation_dialog": question,
        "Stop": idle, "StopFailure": Transition(state: .idle, reason: "error"),
        "Interrupt": Transition(state: .idle, reason: "interrupted"), "SessionEnd": ended,
    ]

    static func hookTransition(event: String, notification: String?, reason: String?) -> Transition {
        let key = event == "Notification" ? "Notification:\(notification ?? "")" : event
        return hookTransitions[key] ?? Transition()
    }

    private static func attachHost(_ patch: inout SessionPatch, agent: AgentKind, environment: IngestEnvironment) {
        if agent == .claude,
            let entry = environment.claudeRegistry().first(where: { $0.sessionID == patch.sessionID }),
            let info = environment.processes.snapshot(pid: entry.pid)
        {
            patch.host = HostIdentity(pid: entry.pid, startMicros: info.startMicros, cardinality: .one)
            patch.surface = entry.surface == .unknown ? nil : entry.surface
            patch.location = capturedLocation(environment.variables)
            return
        }
        guard let info = HostResolver.agentProcess(startingAt: environment.parentPID, processes: environment.processes)
        else { return }
        let cardinality = HostResolver.cardinality(of: info)
        patch.host = HostIdentity(
            pid: info.pid, startMicros: info.startMicros, cardinality: cardinality,
            executable: info.name)
        // A shared server's environment describes the server, not the session's terminal.
        if cardinality == .one { patch.location = capturedLocation(environment.variables) }
    }

    // MARK: Adapters (OpenCode, Pi, omp)

    /// Turns an adapter event (contract v1, see docs/AGENT-SESSIONS.md) into a session update.
    public static func adapter(input: Data, environment: IngestEnvironment) -> IngestOutcome? {
        guard let object = JSONValues.object(input), JSONValues.optionalInt(object["v"]) == 1,
            let agent = identifier(object["agent"]).flatMap(AgentKind.init(rawValue:)),
            agent == .opencode || agent == .pi || agent == .omp,
            let event = identifier(object["event"]), let sessionID = identifier(object["session_id"])
        else { return nil }
        let sequence = JSONValues.optionalInt(object["seq"]) ?? 0
        let stamp = JSONValues.optionalInt(object["ts_ms"]).map { $0 * 1000 + sequence % 1000 }
        var patch = SessionPatch(
            agent: agent, sessionID: sessionID, stateSource: "adapter",
            stateAtMicros: stamp ?? environment.ownStartMicros)
        patch.cwd = path(object["cwd"])
        patch.model = identifier(object["model"])
        patch.parentSessionID = identifier(object["parent_session_id"])
        let transition = adapterTransition(agent: agent, event: event, reason: identifier(object["reason"]))
        patch.state = transition.state
        patch.reason = transition.reason
        patch.nativeState = event
        if transition.state == .ended { patch.endReason = identifier(object["reason"]) ?? event }
        if event == "session_start" || event == "session.created" {
            patch.startedMs = (stamp ?? environment.ownStartMicros) / 1000
        }
        if let pid = JSONValues.optionalInt(object["pid"]), pid > 1, pid < Int64(Int32.max),
            let info = environment.processes.snapshot(pid: Int32(pid))
        {
            let cardinality: HostCardinality = agent == .opencode ? .many : .one
            patch.host = HostIdentity(
                pid: info.pid, startMicros: info.startMicros, cardinality: cardinality,
                executable: info.name)
            if cardinality == .one { patch.location = capturedLocation(environment.variables) }
        }
        let ends = ["agent_settled", "agent_end", "session_shutdown"].contains(event)
        return IngestOutcome(
            patch: patch, event: event, channel: "adapter", adapterVersion: identifier(object["adapter"]),
            catchUpTranscript: ends ? path(object["session_file"]) : nil)
    }

    /// OpenCode plugin and Pi/omp extension events.
    static let adapterTransitions: [String: Transition] = [
        "session_start": idle, "session.created": idle,
        "agent_start": running, "session.execution.started": running, "ui_prompt_end": running,
        "tool_approval_resolved": running, "permission.replied": running, "form.replied": running,
        "form.cancelled": running, "plan_review_resolved": running,
        "agent_settled": idle, "session.execution.succeeded": idle,
        "session.execution.failed": Transition(state: .idle, reason: "error"),
        "session.execution.interrupted": Transition(state: .idle, reason: "interrupted"),
        "tool_approval_requested": permission, "permission.asked": permission,
        "ui_prompt_start": question, "plan_review_requested": question, "form.created": question,
        "session_shutdown": ended, "session.deleted": ended,
    ]

    static func adapterTransition(agent: AgentKind, event: String, reason: String?) -> Transition {
        // Pi may retry after `agent_end`, so only `agent_settled` is final there; omp has no settled event.
        if event == "agent_end" { return agent == .omp ? idle : Transition() }
        return adapterTransitions[event] ?? Transition()
    }

    // MARK: Allowlists

    /// Short identifiers only: ids, event names, reason codes, model names.
    static func identifier(_ value: Any?) -> String? {
        guard let text = JSONValues.string(value), text.utf8.count <= maxIDLength,
            text.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F })
        else { return nil }
        return text
    }

    /// Absolute paths without control characters.
    static func path(_ value: Any?) -> String? {
        guard let text = JSONValues.string(value), text.hasPrefix("/"), text.utf8.count <= maxPathLength,
            !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { return nil }
        return text
    }

    static let locationPatterns: [String: @Sendable (Character) -> Bool] = [
        "KITTY_WINDOW_ID": { $0.isASCIIDigit },
        "KITTY_PID": { $0.isASCIIDigit },
        "REX_BLOCK": { $0.isASCII && ($0.isLetter || $0.isNumber || ":_-.".contains($0)) },
        "REX_SESSION": { $0.isASCII && ($0.isLetter || $0.isNumber || ":_-.".contains($0)) },
        "TMUX_PANE": { $0 == "%" || $0.isASCIIDigit },
        "TERM_PROGRAM": { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) },
        "__CFBundleIdentifier": { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) },
    ]

    /// Only allowlisted, format-checked variables: hook environments also hold API keys.
    public static func capturedLocation(_ variables: [String: String]) -> [String: String]? {
        var location: [String: String] = [:]
        for (name, allowed) in locationPatterns {
            guard let value = variables[name], !value.isEmpty, value.count <= 128, value.allSatisfy(allowed) else {
                continue
            }
            location[name] = value
        }
        return location.isEmpty ? nil : location
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
