import DailyCore
import Foundation

@testable import DailyWorkspace

/// `LuunaWorkReading` with canned responses and gates, for `LuunaWorkStoreTests`; never a real `lu`.
final class WorkReaderFake: LuunaWorkReading, @unchecked Sendable {
    private let lock = NSLock()
    private var boardGate: LuunaGate?
    private var detailGate: LuunaGate?
    private var globalHomeGate: LuunaGate?
    private var boardResponse = Data(#"{"columns":[]}"#.utf8)
    private var ticketResponse = Data("[]".utf8)
    private var detailResponse = Data(#"{"id":"t","project_id":"p","revision":1,"title":"Open","status":"open"}"#.utf8)
    private var homeResponse = Data(#"{"projects":[],"blockers":[]}"#.utf8)
    private var globalHomeResponse = Data(#"{"projects":[],"blockers":[]}"#.utf8)
    private var runsResponse = Data("[]".utf8)
    private var runResponse = Data(#"{"id":"r","project_id":"p","state":"completed"}"#.utf8)
    private var runsGate: LuunaGate?

    private var failure: LuunaReadFailure?
    private var seen: [(String, LuunaConnection)] = []

    var calls: [(String, LuunaConnection)] { lock.withLock { seen } }
    func setBoard(_ data: Data) { lock.withLock { boardResponse = data } }
    func setTickets(_ data: Data) { lock.withLock { ticketResponse = data } }
    func setDetail(_ data: Data) { lock.withLock { detailResponse = data } }
    func setGlobalHome(_ data: Data) { lock.withLock { globalHomeResponse = data } }
    func setRuns(_ data: Data) { lock.withLock { runsResponse = data } }
    func setRun(_ data: Data) { lock.withLock { runResponse = data } }
    func holdRuns() -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { runsGate = gate }
        return gate
    }

    func setFailure(_ value: LuunaReadFailure?) { lock.withLock { failure = value } }
    func holdBoard() -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { boardGate = gate }
        return gate
    }
    func holdNextDetail() -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { detailGate = gate }
        return gate
    }
    func holdGlobalHome() -> LuunaGate {
        let gate = LuunaGate()
        lock.withLock { globalHomeGate = gate }
        return gate
    }

    private struct Response {
        let data: Data
        let failure: LuunaReadFailure?
        let gate: LuunaGate?
    }

    private func response(_ command: String, _ connection: LuunaConnection) -> Response {
        lock.withLock {
            seen.append((command, connection))
            return Response(data: data(for: command), failure: failure, gate: gate(for: command))
        }
    }

    /// The canned response for `command`. Called with the lock held.
    private func data(for command: String) -> Data {
        switch command {
        case "board": return boardResponse
        case "tickets": return ticketResponse
        case "detail": return detailResponse
        case "globalHome": return globalHomeResponse
        case "runs": return runsResponse
        case "run": return runResponse
        default: return homeResponse
        }
    }

    /// The gate held for `command`; a detail gate holds only the next detail read. Called with the lock held.
    private func gate(for command: String) -> LuunaGate? {
        switch command {
        case "board": return boardGate
        case "detail":
            defer { detailGate = nil }
            return detailGate
        case "globalHome": return globalHomeGate
        case "runs": return runsGate
        default: return nil
        }
    }

    private func fetch<Value: Decodable>(_ command: String, _ connection: LuunaConnection) async throws -> Value {
        let response = response(command, connection)
        if let gate = response.gate { await gate.wait() }
        if let failure = response.failure { throw failure }
        return try JSONDecoder().decode(Value.self, from: response.data)
    }
    func board(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaBoard {
        try await fetch("board", connection)
    }
    func tickets(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaTicketRecord] {
        try await fetch("tickets", connection)
    }
    func showTicket(_ ticketID: String, _ connection: LuunaConnection) async throws -> LuunaTicketRecord {
        try await fetch("detail", connection)
    }
    func home(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaHome {
        try await fetch("home", connection)
    }
    func homeAll(_ connection: LuunaConnection) async throws -> LuunaHome {
        try await fetch("globalHome", connection)
    }
    func runs(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaRunRecord] {
        try await fetch("runs", connection)
    }
    func run(_ runID: String, _ connection: LuunaConnection) async throws -> LuunaRunRecord {
        try await fetch("run", connection)
    }
}
