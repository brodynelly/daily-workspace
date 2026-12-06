import Darwin
import Foundation
import XCTest

@testable import AgentSessionsCore

/// `agentctl hook` as agents run it: hook JSON on stdin, nothing on stdout or stderr, exit 0, fast.
/// Each run gets a temp home and state directory, so the real `~/.claude` and `~/.local/state` are never read.
final class HookLatencyTests: XCTestCase {
    private struct Run {
        var status: Int32
        var reason: Process.TerminationReason
        var stdout: Data
        var stderr: Data
        var milliseconds: Double
    }

    private var root: URL!
    private var home: URL { root.appendingPathComponent("home", isDirectory: true) }
    private var state: URL { root.appendingPathComponent("state", isDirectory: true) }
    private var transcript: URL { home.appendingPathComponent(".claude/projects/-w/bench-session.jsonl") }

    override func setUpWithError() throws {
        // A child that exits before reading stdin must fail the write, not kill the test runner.
        signal(SIGPIPE, SIG_IGN)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "agentctl-hook-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for name in FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? [] {
            chmod(root.appendingPathComponent(name).path, 0o700)
        }
        try? FileManager.default.removeItem(at: root)
    }

    private func run(_ arguments: [String], stdin: Data, stateDirectory: URL? = nil) throws -> Run {
        let binary = try XCTUnwrap(AgentControlBuildTests.binary, "agentctl must be built next to the test bundle")
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = [
            "AGENT_SESSIONS_STATE_DIR": (stateDirectory ?? state).path, "HOME": home.path,
            "CFFIXED_USER_HOME": home.path, "PATH": "/usr/bin:/bin", "KITTY_WINDOW_ID": "3",
        ]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // `waitUntilExit` polls the run loop and adds tens of milliseconds; the handler fires at exit.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let started = DispatchTime.now().uptimeNanoseconds
        try process.run()
        try? input.fileHandleForWriting.write(contentsOf: stdin)
        try? input.fileHandleForWriting.close()
        let stdout = output.fileHandleForReading.readDataToEndOfFile()
        let stderr = errors.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
        return Run(
            status: process.terminationStatus, reason: process.terminationReason, stdout: stdout, stderr: stderr,
            milliseconds: elapsed)
    }

    private func assertQuiet(_ run: Run, _ label: String, line: UInt = #line) {
        XCTAssertEqual(run.reason, .exit, "\(label): must exit, not crash", line: line)
        XCTAssertEqual(run.status, 0, label, line: line)
        XCTAssertEqual(String(data: run.stdout, encoding: .utf8), "", "\(label): stdout", line: line)
        XCTAssertEqual(String(data: run.stderr, encoding: .utf8), "", "\(label): stderr", line: line)
    }

    /// A hook payload shaped like Claude Code's, prompt and tool input included.
    private func hookInput(_ event: String, index: Int = 0, session: String = "bench-session") -> Data {
        var object: [String: Any] = [
            "session_id": session, "transcript_path": transcript.path, "cwd": "/Users/someone/project",
            "permission_mode": "default", "hook_event_name": event, "model": "claude-opus-5-5",
        ]
        switch event {
        case "SessionStart": object["source"] = "startup"
        case "UserPromptSubmit": object["prompt"] = "Run the tests and fix whatever fails (\(index))"
        case "PreToolUse", "PostToolUse":
            object["tool_name"] = "Bash"
            object["tool_input"] = ["command": "swift test", "description": "Run the test suite"]
        case "Stop":
            object["stop_hook_active"] = false
            object["last_assistant_message"] = "All tests pass."
        default: break
        }
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return data ?? Data()
    }

    private func writeTranscript() throws {
        try FileManager.default.createDirectory(
            at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        let usage: [String: Any] = ["input_tokens": 10, "output_tokens": 5, "cache_read_input_tokens": 100]
        let lines = (0..<20).map { index -> String in
            let line: [String: Any] = [
                "type": "assistant", "sessionId": "bench-session", "cwd": "/w", "entrypoint": "cli",
                "timestamp": "2026-11-26T04:30:15.123Z",
                "message": ["id": "msg_\(index)", "model": "claude-opus-5-5", "role": "assistant", "usage": usage],
            ]
            let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: transcript)
    }

    func testHookLatencyBenchmark() throws {
        guard ProcessInfo.processInfo.environment["AGENTCTL_BENCH"] == "1" else {
            throw XCTSkip("set AGENTCTL_BENCH=1 to run the agentctl hook latency benchmark")
        }
        try writeTranscript()
        let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop"]
        var durations: [Double] = []
        for index in 0..<200 {
            let event = events[index % events.count]
            let run = try run(["hook", "claude"], stdin: hookInput(event, index: index))
            assertQuiet(run, "run \(index) \(event)")
            durations.append(run.milliseconds)
        }
        durations.sort()
        let p50 = durations[99]
        let p95 = durations[189]
        let slowest = durations[199]
        let spawn = try (0..<20).map { _ in try run(["version"], stdin: Data()).milliseconds }.sorted()[10]
        print(
            String(
                format: "agentctl hook claude x200: p50 %.2f ms, p95 %.2f ms, max %.2f ms (bare spawn p50 %.2f ms)",
                p50, p95, slowest, spawn))
        XCTAssertLessThanOrEqual(p95, 15)
        XCTAssertLessThanOrEqual(slowest, 50)

        let reader = try AgentStoreReader(paths: AgentPaths(home: home, stateDirectory: state))
        // PostToolUse outside attention is a read-only no-op, so 40 of the 200 write nothing.
        XCTAssertEqual(try reader.heartbeats().first?.eventsTotal, 160, "every state-changing event was recorded")
        XCTAssertEqual(Spool.count(state.appendingPathComponent("spool")), 0)
        XCTAssertEqual(try reader.usage(fromMs: 0).count, 20, "Stop caught up the transcript")
    }

    func testValidHookIsRecordedPrivately() throws {
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("SessionStart")), "SessionStart")
        let reader = try AgentStoreReader(paths: AgentPaths(home: home, stateDirectory: state))
        let session = try XCTUnwrap(try reader.sessions(updatedSince: 0).first)
        XCTAssertEqual(session.sessionID, "bench-session")
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(session.stateSource, "hook")
        XCTAssertEqual(session.model, "claude-opus-5-5")
        let database = state.appendingPathComponent("agents.sqlite").path
        let attributes = try FileManager.default.attributesOfItem(atPath: database)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testScanRecoversTheLastQueuedEventWithoutAnotherHook() throws {
        let paths = AgentPaths(home: home, stateDirectory: state)
        var patch = SessionPatch(
            agent: .claude, sessionID: "finished", stateSource: "hook", stateAtMicros: Clock.nowMicroseconds())
        patch.state = .ended
        let outcome = IngestOutcome(
            patch: patch, event: "SessionEnd", channel: "hook", adapterVersion: nil, catchUpTranscript: nil)
        XCTAssertTrue(Spool.write(outcome, to: paths.spool))

        let result = try run(["scan", "--agent", "claude", "--json"], stdin: Data())
        // swiftlint:disable:next optional_data_string_conversion
        XCTAssertEqual(result.status, 0, String(decoding: result.stderr, as: UTF8.self))
        XCTAssertEqual(Spool.count(paths.spool), 0)
        let reader = try AgentStoreReader(paths: paths)
        XCTAssertEqual(try reader.session(agent: .claude, sessionID: "finished")?.state, .ended)
    }

    func testPostToolUseOnlyEndsAttention() throws {
        let reader = { try AgentStoreReader(paths: AgentPaths(home: self.home, stateDirectory: self.state)) }
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PostToolUse")), "PostToolUse with no store")
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path), "nothing to end opens no store")

        assertQuiet(try run(["hook", "claude"], stdin: hookInput("SessionStart")), "SessionStart")
        let started = try XCTUnwrap(try reader().session(agent: .claude, sessionID: "bench-session"))
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PostToolUse")), "PostToolUse while idle")
        XCTAssertEqual(try reader().session(agent: .claude, sessionID: "bench-session"), started, "no write")
        XCTAssertEqual(try reader().heartbeats().first?.eventsTotal, 1)

        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PermissionRequest")), "PermissionRequest")
        XCTAssertEqual(try reader().session(agent: .claude, sessionID: "bench-session")?.state, .attention)
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PostToolUse")), "PostToolUse after approval")
        let resumed = try reader().session(agent: .claude, sessionID: "bench-session")
        XCTAssertEqual(resumed?.state, .running)
        XCTAssertEqual(resumed?.nativeState, "PostToolUse:Bash")
    }

    /// Another session's queued event must not turn an ordinary tool call into a state change.
    func testQueuedEventForAnotherSessionDoesNotWakeAnIdleSession() throws {
        let reader = { try AgentStoreReader(paths: AgentPaths(home: self.home, stateDirectory: self.state)) }
        let spool = state.appendingPathComponent("spool")
        func queueRunning(_ session: String) {
            var patch = SessionPatch(
                agent: .claude, sessionID: session, stateSource: "hook", stateAtMicros: Clock.nowMicroseconds())
            patch.state = .running
            patch.nativeState = "UserPromptSubmit"
            let queued = IngestOutcome(
                patch: patch, event: "UserPromptSubmit", channel: "hook", adapterVersion: nil, catchUpTranscript: nil)
            XCTAssertTrue(Spool.write(queued, to: spool))
        }
        for session in ["session-a", "session-b"] {
            assertQuiet(try run(["hook", "claude"], stdin: hookInput("SessionStart", session: session)), session)
        }
        let idle = try XCTUnwrap(try reader().session(agent: .claude, sessionID: "session-a"))
        XCTAssertEqual(idle.state, .idle)

        queueRunning("session-b")
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PostToolUse", session: "session-a")), "tool A")
        XCTAssertEqual(try reader().session(agent: .claude, sessionID: "session-a"), idle, "A had nothing to end")
        XCTAssertEqual(try reader().session(agent: .claude, sessionID: "session-b")?.state, .running, "B drained")
        XCTAssertEqual(Spool.count(spool), 0)

        // A real prompt still ends after draining someone else's queued event.
        assertQuiet(
            try run(["hook", "claude"], stdin: hookInput("PermissionRequest", session: "session-a")), "prompt A")
        queueRunning("session-b")
        assertQuiet(try run(["hook", "claude"], stdin: hookInput("PostToolUse", session: "session-a")), "approved A")
        XCTAssertEqual(try reader().session(agent: .claude, sessionID: "session-a")?.state, .running)
        XCTAssertEqual(Spool.count(spool), 0)
    }

    func testGarbageStdinExitsZeroSilently() throws {
        let inputs = [
            Data("this is not json {{{".utf8), Data([0xFF, 0xFE, 0x00, 0x01]), Data("[1,2,3]".utf8),
            Data(#"{"hook_event_name":"Stop"}"#.utf8), Data(repeating: 0x7B, count: 300 * 1024),
        ]
        for (index, input) in inputs.enumerated() {
            assertQuiet(try run(["hook", "claude"], stdin: input), "garbage \(index)")
        }
        assertQuiet(try run(["event"], stdin: inputs[0]), "event garbage")
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path), "nothing to record opens no store")
    }

    func testEmptyStdinExitsZeroSilently() throws {
        for arguments in [["hook", "claude"], ["hook", "codex"], ["event"]] {
            assertQuiet(try run(arguments, stdin: Data()), arguments.joined(separator: " "))
        }
        assertQuiet(try run(["hook", "cursor"], stdin: hookInput("Stop")), "unknown agent")
        assertQuiet(try run(["hook"], stdin: hookInput("Stop")), "no agent")
    }

    func testUnwritableStateDirectoryExitsZeroSilently() throws {
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(locked.path, 0o500), 0)
        for directory in [locked, locked.appendingPathComponent("state", isDirectory: true)] {
            for event in ["SessionStart", "Stop"] {
                let run = try run(["hook", "claude"], stdin: hookInput(event), stateDirectory: directory)
                assertQuiet(run, "\(directory.lastPathComponent) \(event)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: locked.path), [])
    }
}
