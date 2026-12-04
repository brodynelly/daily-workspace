import Darwin
import Foundation
import XCTest

@testable import AgentSessionsCore

/// Many `agentctl` processes write at once; each opens its own connection.
final class StoreConcurrencyTests: XCTestCase {
    /// Runs `body`, retrying while SQLite reports busy or locked. Any other error is thrown.
    private static func retryingBusy(attempts: Int = 500, _ body: () throws -> Void) throws {
        for attempt in 1...attempts {
            do {
                return try body()
            } catch let error as SQLiteError where error.isBusy && attempt < attempts {
                usleep(useconds_t.random(in: 200...2_000))
            }
        }
    }

    func testConcurrentWritersLeaveTheStateWithTheNewestStamp() throws {
        let workspace = try TempWorkspace()
        _ = try workspace.store()
        var stamps = Set<Int64>()
        while stamps.count < 32 { stamps.insert(Int64.random(in: 1...1_000_000_000_000)) }
        let states: [SessionState] = [.running, .idle, .attention, .ended]
        let patches = stamps.shuffled().enumerated().map { index, stamp in
            var patch = SessionPatch(agent: .codex, sessionID: "shared", stateSource: "hook", stateAtMicros: stamp)
            patch.state = states[index % states.count]
            patch.nativeState = "writer-\(index)"
            patch.reason = "reason-\(index)"
            if patch.state == .ended { patch.endReason = "end-\(index)" }
            patch.cwd = "/w/\(index)"
            return patch
        }
        let failures = Locked<[String]>([])
        DispatchQueue.concurrentPerform(iterations: patches.count) { index in
            do {
                try Self.retryingBusy {
                    let store = try AgentStore(paths: workspace.paths)
                    try store.apply(patches[index], nowMs: fixtureBaseMs + Int64(index))
                }
            } catch {
                failures.mutate { $0.append("writer \(index): \(error)") }
            }
        }
        XCTAssertEqual(failures.current, [])

        let newest = try XCTUnwrap(patches.max { $0.stateAtMicros < $1.stateAtMicros })
        let session = try XCTUnwrap(try workspace.reader().session(.codex, "shared"))
        XCTAssertEqual(session.stateAtMicros, newest.stateAtMicros)
        XCTAssertEqual(session.state, newest.state)
        XCTAssertEqual(session.nativeState, newest.nativeState)
        XCTAssertEqual(session.reason, newest.reason)
        XCTAssertEqual(session.endReason, newest.endReason)
        XCTAssertEqual(session.endedMs != nil, newest.state == .ended)
        XCTAssertEqual(try workspace.reader().sessions(updatedSince: 0).count, 1)
    }

    func testConcurrentScannersCountEachResponseOnce() throws {
        let workspace = try TempWorkspace()
        _ = try workspace.store()
        for file in 0..<4 {
            let lines = (0..<50).map { line in
                Fixture.claude(session: "S\(file)", message: "msg_\(file)_\(line)", at: fixtureBaseMs + Int64(line))
            }
            try workspace.write(".claude/projects/-w/S\(file).jsonl", lines: lines)
        }
        let reports = Locked<[ScanReport]>([])
        let failures = Locked<[String]>([])
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            do {
                let store = try AgentStore(paths: workspace.paths, busyTimeoutMilliseconds: 10_000)
                let report = LogScanner(store: store, paths: workspace.paths).scan(agents: [.claude])
                reports.mutate { $0.append(report) }
            } catch {
                failures.mutate { $0.append("\(error)") }
            }
        }
        XCTAssertEqual(failures.current, [])
        XCTAssertEqual(reports.current.flatMap(\.errors), [])
        XCTAssertEqual(reports.current.map(\.inserted).reduce(0, +), 200, "every response inserted exactly once")
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).count, 200)
        XCTAssertEqual(try workspace.reader().logCoverage()[.claude]?.files, 4)
    }
}
