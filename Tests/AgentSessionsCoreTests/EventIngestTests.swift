import XCTest

@testable import AgentSessionsCore

/// Hook (Claude Code, Codex) and adapter (OpenCode, Pi, omp) events turned into session patches.
final class EventIngestTests: XCTestCase {
    private struct Case {
        var agent = "pi"
        var event: String
        var extra: [String: Any] = [:]
        var state: SessionState?
        var reason: String?
        var native = ""
    }

    private func hookInput(_ event: String, _ extra: [String: Any] = [:]) -> Data {
        let base: [String: Any] = [
            "session_id": "S", "cwd": "/w", "transcript_path": "/w/t.jsonl", "hook_event_name": event,
            "permission_mode": "default",
        ]
        return Data(Fixture.json(base.merging(extra) { $1 }).utf8)
    }

    private func adapterInput(_ agent: String, _ event: String, _ extra: [String: Any] = [:]) -> Data {
        let base: [String: Any] = [
            "v": 1, "agent": agent, "event": event, "session_id": "A", "ts_ms": 1_795_667_415_123, "seq": 7,
            "cwd": "/w", "adapter": "agent-sessions@1.0.0",
        ]
        return Data(Fixture.json(base.merging(extra) { $1 }).utf8)
    }

    private func hook(_ agent: AgentKind = .claude, _ input: Data, start: Int64 = 1_795_667_415_000_000)
        -> IngestOutcome?
    {
        EventIngest.hook(agent: agent, input: input, environment: ingestEnvironment(start: start))
    }

    private func adapter(_ input: Data) -> IngestOutcome? {
        EventIngest.adapter(input: input, environment: ingestEnvironment())
    }

    // MARK: Hooks

    func testHookEventsMapToSessionStates() {
        let cases = [
            Case(event: "SessionStart", extra: ["source": "startup"], state: .idle, native: "SessionStart:startup"),
            Case(event: "UserPromptSubmit", extra: ["prompt": "fix it"], state: .running, native: "UserPromptSubmit"),
            Case(event: "PreToolUse", extra: ["tool_name": "Bash"], state: .running, native: "PreToolUse:Bash"),
            Case(
                event: "PermissionRequest", extra: ["tool_name": "Bash"], state: .attention, reason: "permission",
                native: "PermissionRequest:Bash"),
            Case(
                event: "Notification", extra: ["notification_type": "permission_prompt"], state: .attention,
                reason: "permission", native: "Notification"),
            Case(event: "Notification", extra: ["notification_type": "idle_prompt"], native: "Notification"),
            Case(event: "Stop", state: .idle, native: "Stop"),
            Case(event: "StopFailure", state: .idle, reason: "error", native: "StopFailure"),
            Case(event: "Interrupt", state: .idle, reason: "interrupted", native: "Interrupt"),
            Case(event: "SessionEnd", extra: ["reason": "logout"], state: .ended, native: "SessionEnd"),
            Case(event: "SomethingNew", native: "SomethingNew"),
        ]
        for agent in [AgentKind.claude, .codex] {
            for item in cases {
                let label = "\(agent) \(item.event) \(item.extra)"
                let patch = hook(agent, hookInput(item.event, item.extra))?.patch
                XCTAssertEqual(patch?.agent, agent, label)
                XCTAssertEqual(patch?.state, item.state, label)
                XCTAssertEqual(patch?.reason, item.reason, label)
                XCTAssertEqual(patch?.nativeState, item.native, label)
                XCTAssertEqual(patch?.endReason, item.state == .ended ? "logout" : nil, label)
            }
        }
    }

    func testHookSequenceDrivesTheStoredState() throws {
        let workspace = try TempWorkspace()
        let store = try workspace.store()
        let steps = [
            Case(event: "SessionStart", extra: ["source": "startup"], state: .idle),
            Case(event: "UserPromptSubmit", state: .running),
            Case(event: "PermissionRequest", extra: ["tool_name": "Bash"], state: .attention, reason: "permission"),
            Case(
                event: "Notification", extra: ["notification_type": "idle_prompt"], state: .attention,
                reason: "permission"),
            Case(event: "PostToolUse", extra: ["tool_name": "Bash"], state: .running),
            Case(event: "Stop", state: .idle),
            Case(event: "SessionEnd", extra: ["reason": "prompt_input_exit"], state: .ended),
            Case(event: "SessionStart", extra: ["source": "resume"], state: .idle),
        ]
        var micros: Int64 = 1_795_667_415_000_000
        for step in steps {
            micros += 1_000_000
            let outcome = try XCTUnwrap(hook(.claude, hookInput(step.event, step.extra), start: micros))
            try store.apply(outcome.patch, nowMs: micros / 1000)
            let session = try XCTUnwrap(try workspace.reader().session(.claude, "S"))
            XCTAssertEqual(session.state, step.state, step.event)
            XCTAssertEqual(session.reason, step.reason, step.event)
            XCTAssertEqual(session.endReason, step.state == .ended ? "prompt_input_exit" : nil, step.event)
        }
        XCTAssertEqual(try workspace.reader().session(.claude, "S")?.startedMs, 1_795_667_416_000)
    }

    func testHookStampsTheStateWithItsOwnStartTime() throws {
        let outcome = try XCTUnwrap(hook(.claude, hookInput("SessionStart"), start: 1_795_667_415_000_000))
        XCTAssertEqual(outcome.patch.stateSource, "hook")
        XCTAssertEqual(outcome.patch.stateAtMicros, 1_795_667_415_000_000)
        XCTAssertEqual(outcome.patch.startedMs, 1_795_667_415_000)
        XCTAssertEqual(outcome.patch.cwd, "/w")
        XCTAssertEqual(outcome.patch.transcriptPath, "/w/t.jsonl")
        XCTAssertEqual(outcome.event, "SessionStart")
        XCTAssertEqual(outcome.channel, "hook")
        XCTAssertNil(outcome.adapterVersion)
        XCTAssertNil(hook(.claude, hookInput("Stop"))?.patch.startedMs, "only SessionStart sets the start")
    }

    func testOnlyTurnEndingHooksCatchUpTheTranscript() {
        for event in ["Stop", "StopFailure", "SessionEnd", "Interrupt"] {
            XCTAssertEqual(hook(.claude, hookInput(event))?.catchUpTranscript, "/w/t.jsonl", event)
        }
        for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "Notification"] {
            XCTAssertNil(hook(.claude, hookInput(event))?.catchUpTranscript, event)
        }
    }

    func testHookRejectsOtherAgentsAndMalformedInput() {
        for agent in [AgentKind.pi, .omp, .opencode] {
            XCTAssertNil(hook(agent, hookInput("Stop")), "\(agent)")
        }
        let malformed = [
            Data("garbage".utf8), Data(), Data("[]".utf8), Data(Fixture.json(["hook_event_name": "Stop"]).utf8),
            Data(Fixture.json(["session_id": "S"]).utf8),
            Data(Fixture.json(["hook_event_name": "Stop", "session_id": "has space"]).utf8),
            Data(Fixture.json(["hook_event_name": "Stop", "session_id": String(repeating: "x", count: 201)]).utf8),
        ]
        for input in malformed {
            XCTAssertNil(hook(.claude, input), String(data: input, encoding: .utf8) ?? "<not UTF-8>")
        }
    }

    func testHookKeepsOnlyWellFormedPathsAndIdentifiers() {
        let messy = hook(
            .claude,
            hookInput(
                "Stop",
                [
                    "cwd": "relative/dir", "transcript_path": "/w/t\n.jsonl",
                    "model": ["id": "claude-opus-5-5", "display_name": "Opus 5.5"],
                ]))?.patch
        XCTAssertNil(messy?.cwd)
        XCTAssertNil(messy?.transcriptPath)
        XCTAssertEqual(messy?.model, "claude-opus-5-5")
        XCTAssertEqual(hook(.codex, hookInput("Stop", ["model": "gpt-6.1-sol"]))?.patch.model, "gpt-6.1-sol")
        XCTAssertNil(hook(.codex, hookInput("Stop", ["model": "gpt 6"]))?.patch.model)
    }

    // MARK: Adapters

    func testAdapterEventsMapToSessionStates() {
        let cases = [
            Case(agent: "opencode", event: "session.created", state: .idle),
            Case(agent: "opencode", event: "session.execution.started", state: .running),
            Case(agent: "opencode", event: "permission.asked", state: .attention, reason: "permission"),
            Case(agent: "opencode", event: "permission.replied", state: .running),
            Case(agent: "opencode", event: "session.execution.failed", state: .idle, reason: "error"),
            Case(agent: "opencode", event: "session.execution.interrupted", state: .idle, reason: "interrupted"),
            Case(agent: "opencode", event: "session.deleted", state: .ended),
            Case(agent: "pi", event: "session_start", state: .idle),
            Case(agent: "pi", event: "agent_start", state: .running),
            Case(agent: "pi", event: "tool_approval_requested", state: .attention, reason: "permission"),
            Case(agent: "pi", event: "agent_settled", state: .idle),
            Case(agent: "pi", event: "agent_end"),
            Case(agent: "omp", event: "agent_end", state: .idle),
            Case(agent: "omp", event: "ui_prompt_start", state: .attention, reason: "question"),
            Case(agent: "omp", event: "plan_review_requested", state: .attention, reason: "question"),
            Case(agent: "omp", event: "plan_review_resolved", state: .running),
            Case(agent: "omp", event: "tool_approval_resolved", state: .running),
            Case(agent: "opencode", event: "form.created", state: .attention, reason: "question"),
            Case(agent: "omp", event: "session_shutdown", state: .ended),
        ]
        for item in cases {
            let label = "\(item.agent) \(item.event)"
            let patch = adapter(adapterInput(item.agent, item.event))?.patch
            XCTAssertEqual(patch?.agent.rawValue, item.agent, label)
            XCTAssertEqual(patch?.state, item.state, label)
            XCTAssertEqual(patch?.reason, item.reason, label)
            XCTAssertEqual(patch?.nativeState, item.event, label)
            XCTAssertEqual(patch?.endReason, item.state == .ended ? item.event : nil, label)
        }
    }

    func testAdapterStampsStateFromEventTimeAndSequence() throws {
        let outcome = try XCTUnwrap(adapter(adapterInput("pi", "session_start", ["model": "gpt-6.1-sol"])))
        XCTAssertEqual(outcome.patch.stateSource, "adapter")
        XCTAssertEqual(outcome.patch.stateAtMicros, 1_795_667_415_123_007)
        XCTAssertEqual(outcome.patch.startedMs, 1_795_667_415_123)
        XCTAssertEqual(outcome.patch.cwd, "/w")
        XCTAssertEqual(outcome.patch.model, "gpt-6.1-sol")
        XCTAssertEqual(outcome.channel, "adapter")
        XCTAssertEqual(outcome.event, "session_start")
        XCTAssertEqual(outcome.adapterVersion, "agent-sessions@1.0.0")

        var unstamped = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: adapterInput("pi", "agent_start")) as? [String: Any])
        unstamped["ts_ms"] = nil
        let fallback = adapter(Data(Fixture.json(unstamped).utf8))?.patch
        XCTAssertEqual(fallback?.stateAtMicros, 1_795_667_415_000_000, "without ts_ms the event uses agentctl's start")
    }

    func testAdapterSessionStartWithoutATimestampStartsWhenAgentctlRan() throws {
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: adapterInput("omp", "session_start")) as? [String: Any])
        object["ts_ms"] = nil
        let patch = try XCTUnwrap(adapter(Data(Fixture.json(object).utf8))?.patch)
        XCTAssertEqual(patch.stateAtMicros, 1_795_667_415_000_000)
        XCTAssertEqual(patch.startedMs, 1_795_667_415_000, "not 0, which would read as 1970")
    }

    func testAdapterRequiresContractVersionOne() {
        let versions: [Any] = [2, 0, "1", NSNull(), true]
        for version in versions {
            XCTAssertNil(adapter(adapterInput("pi", "agent_start", ["v": version])), "\(version)")
        }
        var missing = (try? JSONSerialization.jsonObject(with: adapterInput("pi", "agent_start"))) as? [String: Any]
        missing?["v"] = nil
        XCTAssertNil(adapter(Data(Fixture.json(missing ?? [:]).utf8)))
        XCTAssertNotNil(adapter(adapterInput("pi", "agent_start")))
    }

    func testAdapterRejectsUnknownAndHookAgents() {
        for agent in ["cursor", "claude", "codex", "", "PI"] {
            XCTAssertNil(adapter(adapterInput(agent, "agent_start")), agent)
        }
        XCTAssertNil(adapter(adapterInput("pi", "agent_start", ["session_id": ""])))
        XCTAssertNil(adapter(Data("not json".utf8)))
    }

    func testUnknownAdapterEventKeepsItsNativeNameWithoutAState() throws {
        let patch = try XCTUnwrap(adapter(adapterInput("opencode", "message.part.updated"))?.patch)
        XCTAssertNil(patch.state)
        XCTAssertNil(patch.reason)
        XCTAssertEqual(patch.nativeState, "message.part.updated")
    }

    func testAdapterCatchUpNamesTheSessionFile() {
        let file = ["session_file": "/home/.pi/agent/sessions/--w--/P.jsonl"]
        for event in ["agent_settled", "agent_end", "session_shutdown"] {
            XCTAssertEqual(adapter(adapterInput("pi", event, file))?.catchUpTranscript, file["session_file"], event)
        }
        XCTAssertNil(adapter(adapterInput("pi", "agent_start", file))?.catchUpTranscript)
        XCTAssertNil(
            adapter(adapterInput("pi", "agent_settled", ["session_file": "relative.jsonl"]))?.catchUpTranscript)
    }
}
