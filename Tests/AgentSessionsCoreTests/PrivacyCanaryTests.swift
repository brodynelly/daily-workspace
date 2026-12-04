import XCTest

@testable import AgentSessionsCore

/// Prompts, tool input, messages, errors, titles and secrets in the environment never reach disk.
final class PrivacyCanaryTests: XCTestCase {
    private let canary = "CANARY-7f3a"

    func testCanaryNeverReachesTheDatabaseOrTheSpool() throws {
        let workspace = try TempWorkspace()
        let store = try workspace.store()
        let outcomes = hookOutcomes() + adapterOutcomes()
        XCTAssertEqual(outcomes.count, 29)
        for outcome in outcomes {
            try store.apply(outcome.patch, nowMs: fixtureBaseMs)
            try store.recordHeartbeat(
                agent: outcome.patch.agent, channel: outcome.channel, adapterVersion: outcome.adapterVersion,
                event: outcome.event, nowMs: fixtureBaseMs)
            XCTAssertTrue(Spool.write(outcome, to: workspace.paths.spool))
        }
        try writeLogs(workspace)
        let report = LogScanner(store: store, paths: workspace.paths, clock: { fixtureBaseMs }).scan()
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(report.inserted, 7)

        let spooled = workspace.stateFiles().filter { $0.path.contains("/spool/") }
        XCTAssertEqual(spooled.count, outcomes.count)
        try assertNoCanary(in: workspace.stateFiles())
        XCTAssertEqual(Spool.drain(workspace.paths.spool, into: store, nowMs: fixtureBaseMs + 1), outcomes.count)

        let files = workspace.stateFiles()
        XCTAssertTrue(files.contains { $0.lastPathComponent == "agents.sqlite" })
        XCTAssertTrue(files.contains { $0.lastPathComponent == "agents.sqlite-wal" })
        // The bytes do hold what the store was meant to keep, so the check below is not vacuous.
        let bytes = try files.map { try Data(contentsOf: $0) }
        XCTAssertTrue(bytes.contains { $0.range(of: Data("privacy-claude".utf8)) != nil })
        try assertNoCanary(in: files)
    }

    private func assertNoCanary(in files: [URL], line: UInt = #line) throws {
        XCTAssertFalse(files.isEmpty, line: line)
        for file in files {
            let data = try Data(contentsOf: file)
            XCTAssertNil(data.range(of: Data(canary.utf8)), "\(file.lastPathComponent) holds the canary", line: line)
        }
    }

    private var environment: IngestEnvironment {
        ingestEnvironment(
            variables: [
                "ANTHROPIC_API_KEY": canary, "OPENAI_API_KEY": "sk-\(canary)", "KITTY_WINDOW_ID": canary,
                "TMUX_PANE": "%\(canary)", "REX_BLOCK": "blk \(canary)", canary: "1", "TERM_PROGRAM": "kitty",
            ],
            parentPID: 300,
            processes: FakeProcesses([
                fakeProcess(300, parent: 50, name: "codex"), fakeProcess(4242, parent: 50, name: "claude"),
            ]),
            registry: [
                ClaudeRegistryEntry(pid: 4242, sessionID: "privacy-claude", cwd: "/w", status: "busy", name: canary)
            ])
    }

    private func hookOutcomes() -> [IngestOutcome] {
        let events: [[String: Any]] = [
            ["hook_event_name": "UserPromptSubmit", "prompt": canary],
            ["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "echo \(canary)"]],
            [
                "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": ["command": canary],
                "tool_response": ["stdout": canary],
            ],
            [
                "hook_event_name": "Notification", "notification_type": "permission_prompt",
                "message": "Claude needs your permission: \(canary)", "title": canary,
            ],
            ["hook_event_name": "Stop", "last_assistant_message": canary, "stop_hook_active": false],
            ["hook_event_name": "StopFailure", "error": canary, "error_details": canary],
            ["hook_event_name": "SessionEnd", "reason": "other", "title": canary],
        ]
        var outcomes: [IngestOutcome] = []
        for agent in [AgentKind.claude, .codex] {
            for event in events {
                let object = event.merging(
                    ["session_id": "privacy-\(agent.rawValue)", "cwd": "/w", "transcript_path": "/w/t.jsonl"]
                ) { $1 }
                let input = Data(Fixture.json(object).utf8)
                if let outcome = EventIngest.hook(agent: agent, input: input, environment: environment) {
                    outcomes.append(outcome)
                }
            }
        }
        return outcomes
    }

    private func adapterOutcomes() -> [IngestOutcome] {
        let events: [[String: Any]] = [
            ["event": "session_start", "title": canary],
            ["event": "agent_start", "prompt": canary],
            ["event": "tool_approval_requested", "message": canary, "tool_input": ["path": canary]],
            ["event": "agent_settled", "error": canary, "last_assistant_message": canary],
            ["event": "message.part.updated", "text": canary],
        ]
        var outcomes: [IngestOutcome] = []
        for agent in ["opencode", "pi", "omp"] {
            for event in events {
                let object = event.merging(
                    ["v": 1, "agent": agent, "session_id": "privacy-\(agent)", "ts_ms": fixtureBaseMs, "pid": 4242]
                ) { $1 }
                if let outcome = EventIngest.adapter(input: Data(Fixture.json(object).utf8), environment: environment) {
                    outcomes.append(outcome)
                }
            }
        }
        return outcomes
    }

    private func writeLogs(_ workspace: TempWorkspace) throws {
        try workspace.write(
            ".claude/projects/-w/privacy-claude.jsonl",
            lines: [
                Fixture.claudeUser(session: "privacy-claude", text: canary),
                Fixture.claude(session: "privacy-claude", message: "msg_p1", text: canary),
                Fixture.json(["type": "summary", "summary": canary, "leafUuid": "u1"]),
            ])
        try workspace.write(
            ".codex/sessions/2026/11/26/rollout-privacy.jsonl",
            lines: [
                Fixture.codexMeta(session: "privacy-codex"),
                Fixture.codexTurn("t1", model: "gpt-6.1-sol", extra: ["user_instructions": canary]),
                Fixture.codex("event_msg", ["type": "user_message", "message": canary]),
                Fixture.codex(
                    "response_item",
                    ["type": "message", "role": "user", "content": [["type": "input_text", "text": canary]]]),
                Fixture.codexRecord(
                    response: "rp1", turn: "t1", session: "privacy-codex",
                    usage: Fixture.codexUsage(input: 10, cached: 0, output: 5, reasoning: 0)),
            ])
        for (folder, agent) in [(".pi", "pi"), (".omp", "omp")] {
            try workspace.write(
                "\(folder)/agent/sessions/--w--/privacy.jsonl",
                lines: [
                    Fixture.piHeader(session: "privacy-\(agent)"),
                    Fixture.piMessage(entry: "u1", response: nil, role: "user", text: canary),
                    Fixture.piMessage(entry: "e1", response: "rp-\(agent)", text: canary),
                    Fixture.ompModelUsage(entry: "m1", purpose: "title"),
                ])
        }
        let openCode = try OpenCodeFixture(at: workspace.paths.openCodeDatabase)
        try openCode.session("privacy-opencode", directory: "/w", created: fixtureBaseMs, title: canary)
        try openCode.message(
            "mp1", session: "privacy-opencode", created: fixtureBaseMs, updated: fixtureBaseMs,
            data: OpenCodeFixture.assistant(text: canary))
    }
}
