import DailyCore
import Foundation
import XCTest

@testable import DailyWorkspace

/// Real-shaped Luuna responses, from the runtime's handlers and the TypeScript client's types.
enum LuunaFixtures {
    static let health = Data(
        """
        {"status":"ok","pi_version":"0.66.1","pi_version_status":"required; checked on every run",
         "native_execution":true,"build_identity":"sha256:5d0c","build_rustc":"rustc 1.91.0",
         "build_rustc_sha256":"8e1f","build_rustc_wrapper":"none","build_flags":"profile=release"}
        """.utf8)

    static let projects = Data(
        """
        [{"id":"daily-workspace","name":"Daily Workspace","revision":3,"manifest_hash":"sha256:ab12",
          "created_at":"2026-11-02T09:14:03.512Z","updated_at":"2026-11-12T18:50:20.997716Z"}]
        """.utf8)

    static let project = Data(
        """
        {"project":{"id":"daily-workspace","name":"Daily Workspace","revision":3,"manifest_hash":null,
                    "created_at":"2026-11-02T09:14:03Z","updated_at":"2026-11-12T18:50:20Z"},
         "repositories":[],"manifest":null,"discovery":null}
        """.utf8)

    static let components = Data(
        """
        {"enabled":false,"workspace_path":"/tmp/luuna-fixture/projects/daily-workspace",
         "reason":"Component toolchain unavailable; configure a verified native component manifest and restart",
         "adapters":[]}
        """.utf8)

    static let healthValue: LuunaHealth = decode(health)
    static let projectsValue: [LuunaProjectRecord] = decode(projects)
    static let projectValue: LuunaProjectView = decode(project)
    static let componentsValue: LuunaComponentStatus = decode(components)

    private static func decode<Value: Decodable>(_ data: Data) -> Value {
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            preconditionFailure("Luuna fixture does not decode: \(error)")
        }
    }
}

/// Lets a test hold a read in flight until it says so.
final class LuunaGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var arrived = false

    var hasArrived: Bool { lock.withLock { arrived } }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                arrived = true
                if opened { return true }
                waiter = continuation
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let continuation = lock.withLock {
            opened = true
            defer { waiter = nil }
            return waiter
        }
        continuation?.resume()
    }

    /// Waits (up to two seconds) until a read is held at the gate.
    func waitForArrival(file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<400 where !hasArrived {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(hasArrived, "No read reached the gate", file: file, line: line)
    }
}

/// A scripted `LuunaRuntimeReading`. Thread-safe: the store runs project detail and component reads concurrently.
final class FakeLuunaReader: LuunaRuntimeReading, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [String: Result<Any, LuunaReadFailure>] = [
        "health": .success(LuunaFixtures.healthValue),
        "projects": .success(LuunaFixtures.projectsValue),
        "project": .success(LuunaFixtures.projectValue),
        "components": .success(LuunaFixtures.componentsValue),
    ]
    private var gates: [String: LuunaGate] = [:]
    private var log: [(call: String, connection: LuunaConnection)] = []

    var calls: [String] { lock.withLock { log.map(\.call) } }
    var connections: [LuunaConnection] { lock.withLock { log.map(\.connection) } }

    func set<Value>(_ call: String, _ result: Result<Value, LuunaReadFailure>) {
        lock.withLock { results[call] = result.map { $0 as Any } }
    }

    func hold(_ call: String) -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { gates[call] = gate }
        return gate
    }

    func health(_ connection: LuunaConnection) async throws -> LuunaHealth {
        try await answer("health", connection)
    }

    func projects(_ connection: LuunaConnection) async throws -> [LuunaProjectRecord] {
        try await answer("projects", connection)
    }

    func project(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaProjectView {
        try await answer("project", connection)
    }

    func components(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaComponentStatus {
        try await answer("components", connection)
    }

    private func answer<Value>(_ call: String, _ connection: LuunaConnection) async throws -> Value {
        let gate = lock.withLock {
            log.append((call, connection))
            return gates[call]
        }
        await gate?.wait()
        let result = lock.withLock { results[call] }
        switch result {
        case .success(let value as Value): return value
        case .failure(let failure): throw failure
        default: throw LuunaReadFailure.undecodable
        }
    }
}

extension LuunaConnection {
    static let fixture = LuunaConnection(origin: .standard, token: "test-token-not-a-secret")
}

/// Real-shaped `lu memory`, `lu prompts`, `lu intent-show` and `lu intent-proposals` output (checked against the
/// live runtime and `packages/api-client/src/index.ts`, 2026-12-05).
enum LuunaKnowledgeFixtures {
    static let memory = """
        [{"id":"mem-a78f","scope":"project",
          "content":"Keep deterministic contracts independent of HTTP and UI. Storage gates authoritative transitions; runtime composes adapters.",
          "provenance":"Luuna exploration exploration-7000, architecture explorer (pattern, foundational; files crates/luuna-domain/src/lib.rs, Cargo.toml)",
          "hash":"sha256:72f814a9c82f","created_at":"2026-12-05T01:30:16.379463+00:00"},
         {"id":"mem-b836","scope":"project",
          "content":"Separate Cargo build boundaries: root crates and the desktop workspace. Root checks do not cover the native host.",
          "provenance":"Luuna exploration exploration-7000, architecture explorer (reference; files Cargo.toml, apps/desktop/package.json)",
          "hash":"sha256:49ac52ea009a","created_at":"2026-12-05T01:30:17.069125+00:00"},
         {"id":"mem-c101","scope":"process",
          "content":"Deterministic contracts and authoritative storage transitions are reviewed before each release.",
          "provenance":"Release review (files docs/RELEASING.md)","hash":"sha256:aa01bb02cc03"},
         {"id":"mem-d202","scope":"project",
          "content":"Desktop builds use npm for the frontend only; the native host builds with its own Cargo workspace.",
          "provenance":"Manual note (files apps/desktop/package.json)","hash":"sha256:bb02cc03dd04"},
         {"id":"mem-e303","scope":"process",
          "content":"Baseline checks run cargo test and the contract script before a candidate is reviewed.",
          "provenance":"Testing explorer (convention; files scripts/check-contracts.mjs, Cargo.toml)","hash":"sha256:cc03dd04ee05"}]
        """

    static let prompts = """
        [{"name":"implement","version":3,"hash":"sha256:0c1d2e3f4a5b"},{"name":"implement","version":2,"hash":"sha256:9a8b"},
         {"name":"review","version":1,"hash":"sha256:9e8f7a6b5c4d"},{"name":"explore","version":4}]
        """

    static let emptyIntent = """
        {"settings":{"project":"daily-workspace","version":"1","tier":2,"agent_timeout_seconds":120,
         "proposal_limit":10,"sprout_limit":5,"questions_per_session":3,"proposal_ttl_days":14,"sprout_ttl_days":30,
         "view_write":false,"flow_heading":true},"nodes":[],"edges":[]}
        """

    static let intent = """
        {"settings":{"project":"daily-workspace","version":"1","tier":2,"agent_timeout_seconds":120,
                     "proposal_limit":10,"sprout_limit":5,"questions_per_session":3,"proposal_ttl_days":14,
                     "sprout_ttl_days":30,"view_write":false,"flow_heading":true},
         "nodes":[{"id":"n-why","kind":"why","slug":"own-the-day","status":"accepted","author":"brody",
                   "createdAt":"2026-12-01T10:00:00Z"},
                  {"id":"n-goal","kind":"goal","slug":"one-window","status":"accepted","author":"brody",
                   "createdAt":"2026-12-01T10:05:00Z","decidedBy":"brody"},
                  {"id":"n-goal2","kind":"goal","slug":"resume-from-verified-context","status":"accepted",
                   "author":"brody","createdAt":"2026-12-01T10:07:00Z"},
                  {"id":"n-idea","kind":"idea","slug":"luuna-first-projects","status":"growing","author":"agent",
                   "createdAt":"2026-12-02T09:00:00Z"}],
         "edges":[{"id":"e1","from":"n-goal","to":"n-why","rel":"serves","by":"brody","createdAt":"2026-12-01T10:06:00Z"},
                  {"id":"e2","from":"n-goal2","to":"n-why","rel":"serves","by":"brody","createdAt":"2026-12-01T10:08:00Z"},
                  {"id":"e3","from":"n-idea","to":"n-goal","rel":"supports","by":"brody","createdAt":"2026-12-02T09:01:00Z"}]}
        """

    static let proposals = """
        [{"id":"prop-1","kind":"link","from":"n-idea","to":"n-goal2","rel":"supports",
          "reason":"The project board is where a session is resumed.",
          "cites":[{"node":"n-goal2","quote":"resume from verified context"}],"by":"agent","status":"pending",
          "createdAt":"2026-12-03T08:00:00Z"}]
        """

    static func decode<Value: Decodable>(_: Value.Type, _ json: String) -> Result<Value, LuunaReadFailure> {
        Result { try JSONDecoder().decode(Value.self, from: Data(json.utf8)) }.mapError { _ in .undecodable }
    }
}

/// A scripted `LuunaTicketWriting` for Board ticket changes; it never launches `lu`. Unscripted writes answer with a
/// real-shaped ticket at the next revision.
final class FakeLuunaTicketWriter: LuunaTicketWriting, @unchecked Sendable {
    struct Call: Equatable {
        let command: String
        let ticketID: String?
        let projectID: String?
        let key: String?
        let draft: LuunaTicketDraft?
        let edit: LuunaTicketEdit?
        let reason: String?
        let revision: Int?
        let connection: LuunaConnection
    }

    private let lock = NSLock()
    private var log: [Call] = []
    private var results: [String: [Result<LuunaTicketRecord, LuunaWriteFailure>]] = [:]
    private var gates: [String: LuunaGate] = [:]

    var calls: [Call] { lock.withLock { log } }

    /// Queues answers for `command` ("create", "edit", "close", "reopen"), used in order.
    func script(_ command: String, _ answers: Result<LuunaTicketRecord, LuunaWriteFailure>...) {
        lock.withLock { results[command, default: []].append(contentsOf: answers) }
    }

    func hold(_ command: String) -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { gates[command] = gate }
        return gate
    }

    static func ticket(
        _ id: String, project: String = "daily-workspace", revision: Int, title: String = "Ticket",
        status: String? = nil
    ) -> LuunaTicketRecord {
        var object: [String: Any] = [
            "id": id, "project_id": project, "revision": revision, "title": title, "intent": "Why",
            "acceptance_criteria": ["Done"],
        ]
        if let status { object["status"] = status }
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(LuunaTicketRecord.self, from: data)
        } catch {
            preconditionFailure("Ticket fixture does not decode: \(error)")
        }
    }

    func createTicket(_ draft: LuunaTicketDraft, projectID: String, key: String, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await answer(
            Call(
                command: "create", ticketID: nil, projectID: projectID, key: key, draft: draft, edit: nil,
                reason: nil, revision: nil, connection: connection),
            fallback: Self.ticket("tkt_new000000001", project: projectID, revision: 1, title: draft.title))
    }

    func editTicket(_ ticketID: String, _ edit: LuunaTicketEdit, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await answer(
            Call(
                command: "edit", ticketID: ticketID, projectID: nil, key: nil, draft: nil, edit: edit,
                reason: nil, revision: revision, connection: connection),
            fallback: Self.ticket(ticketID, revision: revision + 1, title: edit.title))
    }

    func closeTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await answer(
            Call(
                command: "close", ticketID: ticketID, projectID: nil, key: nil, draft: nil, edit: nil, reason: reason,
                revision: revision, connection: connection),
            fallback: Self.ticket(ticketID, revision: revision + 1, status: "closed"))
    }

    func reopenTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await answer(
            Call(
                command: "reopen", ticketID: ticketID, projectID: nil, key: nil, draft: nil, edit: nil, reason: reason,
                revision: revision, connection: connection),
            fallback: Self.ticket(ticketID, revision: revision + 1, status: "open"))
    }

    private func answer(_ call: Call, fallback: LuunaTicketRecord) async throws -> LuunaTicketRecord {
        let gate = lock.withLock {
            log.append(call)
            return gates[call.command]
        }
        await gate?.wait()
        let scripted: Result<LuunaTicketRecord, LuunaWriteFailure>? = lock.withLock {
            guard var queue = results[call.command], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            results[call.command] = queue
            return first
        }
        return try (scripted ?? .success(fallback)).get()
    }
}
