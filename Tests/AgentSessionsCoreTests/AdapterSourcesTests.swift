import Darwin
import Foundation
import XCTest

@testable import AgentSessionsCore

/// Runs the generated Pi/omp extensions and OpenCode plugin under bun against fake agent APIs, with
/// `agentctl` replaced by a recorder script, so the real contract v1 payloads are checked end to end.
/// Skipped where bun isn't installed.
final class AdapterSourcesTests: XCTestCase {
    private let bun = "/opt/homebrew/bin/bun"

    private struct Harness {
        let workspace: TempWorkspace
        var events: URL { workspace.root.appendingPathComponent("events.jsonl") }
        var recorder: URL { workspace.root.appendingPathComponent("agentctl") }

        init() throws {
            workspace = try TempWorkspace()
            let script = "#!/bin/sh\nline=$(/bin/cat)\nprintf '%s\\n' \"$line\" >> '\(events.path)'\n"
            try Data(script.utf8).write(to: recorder)
            chmod(recorder.path, 0o755)
        }

        func run(adapter: String, harness: String, bun: String) throws -> String {
            try Data(adapter.utf8).write(to: workspace.root.appendingPathComponent("adapter.ts"))
            let file = workspace.root.appendingPathComponent("harness.ts")
            try Data(harness.utf8).write(to: file)
            let output = try XCTUnwrap(ChildProcess.run([bun, file.path], timeout: 30, maxBytes: 1 << 20))
            XCTAssertEqual(output.status, 0, "bun failed")
            return String(bytes: output.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        /// The recorded events, once `count` have arrived (the sends are detached).
        func recorded(_ count: Int) throws -> [[String: Any]] {
            let deadline = Date().addingTimeInterval(10)
            var lines: [Substring] = []
            while Date() < deadline {
                let text = (try? String(contentsOf: events, encoding: .utf8)) ?? ""
                lines = text.split(separator: "\n")
                if lines.count >= count { break }
                usleep(50_000)
            }
            XCTAssertFalse(((try? String(contentsOf: events, encoding: .utf8)) ?? "").contains("CANARY"))
            return lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
    }

    func testPiAndOmpExtensionsSendIdsOnlyAndNeverThrow() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: bun), "bun is not installed")
        for agent in [AgentKind.pi, .omp] {
            let harness = try Harness()
            let script = """
                import adapter from "./adapter.ts"
                const handlers = new Map<string, Function>()
                adapter({ on: (name: string, handler: Function) => { handlers.set(name, handler) } })
                const ctx = {
                  cwd: "/w/project", model: { id: "test-model" },
                  sessionManager: { getSessionId: () => "s-1", getSessionFile: () => "/w/s-1.jsonl" },
                }
                const broken = { get cwd() { throw new Error("boom") }, sessionManager: { getSessionId: () => { throw new Error("boom") } } }
                for (const handler of handlers.values()) {
                  handler(undefined, undefined)
                  handler({}, broken)
                  handler({ reason: "startup", kind: "confirm", aborted: true, prompt: "CANARY prompt" }, ctx)
                }
                console.log([...handlers.keys()].join(","))
                """
            let names = try harness.run(
                adapter: AdapterSources.extensionSource(agent: agent, agentctl: harness.recorder.path),
                harness: script, bun: bun
            ).split(separator: ",").map(String.init)
            XCTAssertEqual(names.count, agent == .pi ? 6 : 8, "\(agent)")
            let events = try harness.recorded(names.count)
            XCTAssertEqual(Set(events.compactMap { $0["event"] as? String }), Set(names), "\(agent)")
            for event in events {
                XCTAssertEqual(event["v"] as? Int, 1)
                XCTAssertEqual(event["agent"] as? String, agent.rawValue)
                XCTAssertEqual(event["session_id"] as? String, "s-1")
                XCTAssertEqual(event["cwd"] as? String, "/w/project")
                XCTAssertEqual(event["model"] as? String, "test-model")
                XCTAssertEqual(event["session_file"] as? String, "/w/s-1.jsonl")
                XCTAssertEqual(event["adapter"] as? String, "\(agent.rawValue)-extension@\(AdapterSources.version)")
                XCTAssertNotNil(event["pid"] as? Int)
                // Each event round-trips through ingest with the agent's own transition table.
                let data = try JSONSerialization.data(withJSONObject: event)
                XCTAssertNotNil(EventIngest.adapter(input: data, environment: ingestEnvironment()), "\(event)")
            }
            let settled = events.first { $0["event"] as? String == "agent_settled" }
            if agent == .pi { XCTAssertEqual(settled?["reason"] as? String, "interrupted") }
        }
    }

    func testOpenCodePluginFollowsItsOwnDirectoryOnly() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: bun), "bun is not installed")
        let harness = try Harness()
        let script = """
            import plugin from "./adapter.ts"
            async function* stream() {
              yield { type: "session.created", location: { directory: "/w/project" }, data: { sessionID: "ses_1", parentID: "ses_0", title: "CANARY title" } }
              yield { type: "message.part.updated", data: { sessionID: "ses_1", text: "CANARY text" } }
              yield { type: "permission.asked", location: { directory: "/elsewhere" }, data: { sessionID: "ses_2" } }
              yield null
              yield { type: "session.execution.started", data: { sessionID: "ses_1", model: { id: "m-1" } } }
              yield { type: "form.created", data: { form: { sessionID: "ses_1", id: "f1", title: "CANARY question" } } }
              yield { type: "session.execution.interrupted", data: { sessionID: "ses_1", reason: "user" } }
            }
            const dispose = await plugin.setup({ location: { directory: "/w/project" }, event: { subscribe: () => stream() } })
            await new Promise((resolve) => setTimeout(resolve, 100))
            await dispose()
            console.log(plugin.id)
            """
        let id = try harness.run(
            adapter: AdapterSources.openCodeSource(agentctl: harness.recorder.path), harness: script, bun: bun)
        XCTAssertEqual(id, "agent-sessions")
        let events = try harness.recorded(4)
        XCTAssertEqual(
            events.compactMap { $0["event"] as? String }.sorted(),
            ["form.created", "session.created", "session.execution.interrupted", "session.execution.started"])
        XCTAssertTrue(
            events.allSatisfy { $0["session_id"] as? String == "ses_1" && $0["cwd"] as? String == "/w/project" })
        XCTAssertEqual(
            events.first { $0["event"] as? String == "session.created" }?["parent_session_id"] as? String, "ses_0")
        XCTAssertEqual(
            events.first { $0["event"] as? String == "session.execution.started" }?["model"] as? String, "m-1")
        XCTAssertEqual(
            events.first { $0["event"] as? String == "session.execution.interrupted" }?["reason"] as? String, "user")
    }
}
