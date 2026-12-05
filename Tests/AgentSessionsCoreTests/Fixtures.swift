import Darwin
import Foundation
import XCTest

@testable import AgentSessionsCore

/// 2026-11-26T04:30:15.123Z. Fixture timestamps are offsets from it.
let fixtureBaseMs: Int64 = 1_795_667_415_123

/// A throwaway home and state directory under the system temp folder. Every test that touches disk uses
/// one, so nothing ever reads the real `~/.claude`, `~/.codex`, `~/.pi`, `~/.omp` or `~/.local/state`.
final class TempWorkspace {
    let root: URL
    let home: URL
    let paths: AgentPaths

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "agent-sessions-tests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = AgentPaths(home: home, stateDirectory: root.appendingPathComponent("state", isDirectory: true))
    }

    deinit {
        // Undo any permissions a test locked down, then remove everything.
        chmod(root.path, 0o700)
        for name in FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? [] {
            chmod(root.appendingPathComponent(name).path, 0o700)
        }
        try? FileManager.default.removeItem(at: root)
    }

    /// Another state directory under the same home, for comparing a rebuild with the incremental store.
    func paths(state name: String) -> AgentPaths {
        AgentPaths(home: home, stateDirectory: root.appendingPathComponent(name, isDirectory: true))
    }

    func store() throws -> AgentStore { try AgentStore(paths: paths) }

    func reader() throws -> AgentStoreReader { try AgentStoreReader(paths: paths) }

    /// A path under the synthetic home.
    func url(_ relative: String) -> URL { home.appendingPathComponent(relative) }

    /// Writes `lines`, each ending in a newline, creating parent folders.
    @discardableResult
    func write(_ relative: String, lines: [String]) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
        return url
    }

    func append(_ relative: String, text: String) throws {
        let handle = try FileHandle(forWritingTo: url(relative))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    func append(_ relative: String, lines: [String]) throws {
        try append(relative, text: lines.map { $0 + "\n" }.joined())
    }

    /// The bytes of every regular file in the state directory (database, WAL, spool).
    func stateFiles() -> [URL] {
        let names = FileManager.default.enumerator(atPath: paths.stateDirectory.path)?.allObjects as? [String] ?? []
        return names.map { paths.stateDirectory.appendingPathComponent($0) }.filter {
            FileIdentity.of(path: $0.path) != nil
        }
    }
}

/// Synthetic agent log lines in each agent's on-disk format.
enum Fixture {
    static func json(_ object: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// "2026-11-26T04:30:15.123Z" for `fixtureBaseMs`, built without floating point.
    static func iso(_ milliseconds: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let text = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(milliseconds / 1000)))
        return String(text.dropLast()) + String(format: ".%03dZ", Int(milliseconds % 1000))
    }

    // MARK: Claude Code

    static func claudeUsage(
        input: Int = 10, cacheRead: Int = 100, fiveMinute: Int = 20, oneHour: Int = 30, output: Int = 7,
        thinking: Int = 3, speed: String = "standard"
    ) -> [String: Any] {
        [
            "input_tokens": input, "cache_read_input_tokens": cacheRead,
            "cache_creation_input_tokens": fiveMinute + oneHour,
            "cache_creation": ["ephemeral_5m_input_tokens": fiveMinute, "ephemeral_1h_input_tokens": oneHour],
            "output_tokens": output, "output_tokens_details": ["thinking_tokens": thinking], "speed": speed,
            "service_tier": "standard",
        ]
    }

    static func claude(
        session: String = "S", message: String? = "msg_1", request: String? = "req_1",
        model: String = "claude-opus-5-5", at milliseconds: Int64 = fixtureBaseMs, entrypoint: String = "cli",
        subagent: String? = nil, text: String = "hello", usage: [String: Any] = claudeUsage()
    ) -> String {
        var body: [String: Any] = [
            "model": model, "role": "assistant", "content": [["type": "text", "text": text]], "usage": usage,
        ]
        if let message { body["id"] = message }
        var line: [String: Any] = [
            "type": "assistant", "sessionId": session, "cwd": "/w", "entrypoint": entrypoint,
            "timestamp": iso(milliseconds), "isSidechain": subagent != nil, "message": body,
        ]
        if let request { line["requestId"] = request }
        if let subagent { line["agentId"] = subagent }
        return json(line)
    }

    static func claudeUser(session: String = "S", text: String) -> String {
        json([
            "type": "user", "sessionId": session, "cwd": "/w", "timestamp": iso(fixtureBaseMs),
            "message": ["role": "user", "content": text],
        ])
    }

    // MARK: Codex

    /// Codex's own shape: input includes cached and cache-write tokens, output includes reasoning.
    static func codexUsage(input: Int, cached: Int, cacheWrite: Int = 0, output: Int, reasoning: Int) -> [String: Any] {
        [
            "input_tokens": input, "cached_input_tokens": cached, "cache_write_input_tokens": cacheWrite,
            "output_tokens": output, "reasoning_output_tokens": reasoning, "total_tokens": input + output,
        ]
    }

    static func codex(_ type: String, at milliseconds: Int64 = fixtureBaseMs, _ payload: [String: Any]) -> String {
        json(["timestamp": iso(milliseconds), "type": type, "payload": payload])
    }

    static func codexMeta(
        session: String = "S", thread: String? = nil, originator: String = "codex-tui",
        at milliseconds: Int64 = fixtureBaseMs
    ) -> String {
        codex(
            "session_meta", at: milliseconds,
            ["id": thread ?? session, "session_id": session, "cwd": "/w", "originator": originator, "source": "cli"])
    }

    static func codexTurn(_ turn: String, model: String, extra: [String: Any] = [:]) -> String {
        codex("turn_context", ["turn_id": turn, "model": model].merging(extra) { $1 })
    }

    static func codexRecord(
        response: String, turn: String, session: String = "S", thread: String? = nil, usage: [String: Any],
        at milliseconds: Int64 = fixtureBaseMs
    ) -> String {
        codex(
            "token_usage_record", at: milliseconds,
            [
                "thread_id": thread ?? session, "turn_id": turn, "session_id": session, "response_id": response,
                "usage": usage,
            ])
    }

    static func codexTokenCount(total: [String: Any]?, at milliseconds: Int64 = fixtureBaseMs) -> String {
        let limits: [String: Any] = [
            "limit_id": "codex", "primary": ["used_percent": 12.5, "window_minutes": 300, "resets_at": 1_795_700_000],
            "secondary": NSNull(), "plan_type": "pro",
        ]
        let info: Any = total.map { ["total_token_usage": $0, "last_token_usage": $0] } ?? NSNull()
        return codex("event_msg", at: milliseconds, ["type": "token_count", "info": info, "rate_limits": limits])
    }

    // MARK: Pi and omp

    static func piHeader(session: String = "P", at milliseconds: Int64 = fixtureBaseMs) -> String {
        json(["type": "session", "id": session, "cwd": "/w", "timestamp": iso(milliseconds)])
    }

    static func piUsage(
        input: Int = 5, output: Int = 9, cacheRead: Int = 100, cacheWrite: Int = 0, reasoning: Int = 4,
        reasoningKey: String = "reasoning", cost: Double? = 0.0012
    ) -> [String: Any] {
        var usage: [String: Any] = [
            "input": input, "output": output, "cacheRead": cacheRead, "cacheWrite": cacheWrite, reasoningKey: reasoning,
            "totalTokens": input + output + cacheRead + cacheWrite,
        ]
        if let cost { usage["cost"] = ["total": cost] }
        return usage
    }

    static func piMessage(
        entry: String = "e1", response: String? = "r1", role: String = "assistant", model: String = "gpt-6.1-sol",
        usage: [String: Any] = piUsage(), at milliseconds: Int64 = fixtureBaseMs, text: String = "hi"
    ) -> String {
        var message: [String: Any] = [
            "role": role, "provider": "openai", "model": model, "usage": usage,
            "content": [["type": "text", "text": text]],
        ]
        if let response { message["responseId"] = response }
        return json(["type": "message", "id": entry, "timestamp": iso(milliseconds), "message": message])
    }

    static func ompModelUsage(
        entry: String = "m1", purpose: String = "title", usage: [String: Any] = piUsage(cost: nil),
        at milliseconds: Int64 = fixtureBaseMs
    ) -> String {
        json([
            "type": "model_usage", "id": entry, "timestamp": iso(milliseconds), "purpose": purpose, "provider": "x",
            "model": "y", "usage": usage,
        ])
    }
}

/// A synthetic OpenCode database with the two tables the reader selects from.
final class OpenCodeFixture {
    let connection: SQLiteConnection

    init(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        connection = try SQLiteConnection(path: url.path, readOnly: false)
        try connection.execute(
            """
            CREATE TABLE session_message(id TEXT PRIMARY KEY, session_id TEXT, type TEXT, seq INTEGER,
                time_created INTEGER, time_updated INTEGER, data TEXT);
            CREATE TABLE session_v2(id TEXT PRIMARY KEY, directory TEXT, parent_id TEXT, time_created INTEGER,
                title TEXT);
            """)
    }

    func session(_ id: String, directory: String, parent: String? = nil, created: Int64, title: String = "t") throws {
        try connection.prepare("INSERT OR REPLACE INTO session_v2 VALUES (?, ?, ?, ?, ?)").run(
            [.text(id), .text(directory), .optional(parent), .int(created), .text(title)])
    }

    func message(
        _ id: String, session: String, type: String = "assistant", created: Int64, updated: Int64, data: String
    ) throws {
        try connection.prepare("INSERT OR REPLACE INTO session_message VALUES (?, ?, ?, ?, ?, ?, ?)").run(
            [.text(id), .text(session), .text(type), .int(1), .int(created), .int(updated), .text(data)])
    }

    static func assistant(
        model: String = "claude-opus-5-5", input: Int = 10, output: Int = 20, reasoning: Int = 5,
        cacheRead: Int = 100, cacheWrite: Int = 7, cost: Double = 0.01, text: String = "a reply"
    ) -> String {
        Fixture.json([
            "role": "assistant", "model": ["id": model, "providerID": "anthropic"],
            "tokens": [
                "input": input, "output": output, "reasoning": reasoning,
                "cache": ["read": cacheRead, "write": cacheWrite],
            ],
            "cost": cost, "parts": [["type": "text", "text": text]],
        ])
    }
}

/// Feeds lines to a parser the way `LogScanner` does and returns what it produced plus its saved context.
func parseLines<Parser: LogParser>(
    _ type: Parser.Type, _ lines: [String], path: String = "/fixture/log.jsonl", context: String? = nil
) -> (chunk: LogChunk, context: String?) {
    var parser = Parser(path: path, context: context)
    var chunk = LogChunk()
    for line in lines { parser.consume(Data(line.utf8), into: &chunk) }
    parser.finish(into: &chunk)
    return (chunk, parser.context)
}

func totalUsage(_ records: [UsageRecord]) -> TokenUsage {
    records.reduce(TokenUsage()) { $0 + $1.usage }
}

func usageRecord(
    _ key: String, session: String = "S", at milliseconds: Int64 = fixtureBaseMs, agent: AgentKind = .claude,
    model: String = "claude-opus-5-5", usage: TokenUsage = TokenUsage(input: 1, output: 1), reported: Double? = nil
) -> UsageRecord {
    UsageRecord(
        agent: agent, responseKey: key, sessionID: session, model: model, timestampMs: milliseconds, usage: usage,
        reportedCostUSD: reported)
}

// MARK: Processes

/// Process liveness from a fixed table, so merge and ingest decisions are tested without real processes.
struct FakeProcesses: ProcessLiveness {
    var table: [Int32: ProcessInfoSnapshot] = [:]

    init(_ processes: [ProcessInfoSnapshot] = []) {
        for process in processes { table[process.pid] = process }
    }

    func snapshot(pid: Int32) -> ProcessInfoSnapshot? { table[pid] }
}

func fakeProcess(_ pid: Int32, parent: Int32, start: Int64 = 1_000_000, name: String) -> ProcessInfoSnapshot {
    ProcessInfoSnapshot(pid: pid, parentPID: parent, startMicros: start, name: name)
}

/// The ingest's view of the world. Parent pid 0 means "no resolvable host".
func ingestEnvironment(
    variables: [String: String] = [:], parentPID: Int32 = 0, start: Int64 = 1_795_667_415_000_000,
    processes: FakeProcesses = FakeProcesses(), registry: [ClaudeRegistryEntry] = []
) -> IngestEnvironment {
    IngestEnvironment(
        variables: variables, parentPID: parentPID, ownStartMicros: start, processes: processes,
        claudeRegistry: { registry })
}

/// A value shared between threads in concurrency tests.
final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    var current: Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func mutate(_ body: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&value)
    }
}

extension AgentStoreReader {
    func session(_ agent: AgentKind, _ id: String) throws -> StoredSession? {
        try sessions(updatedSince: 0).first { $0.agent == agent && $0.sessionID == id }
    }
}
