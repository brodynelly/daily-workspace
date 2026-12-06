import Foundation
import XCTest

@testable import DailyWorkspace

final class LuunaCredentialSharerTests: XCTestCase {
    private struct Call {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
        let input: Data
    }

    private final class FakeRunner: LuunaInputRunning, @unchecked Sendable {
        let lock = NSLock()
        var exitStatus: Int32 = 0
        var error: Error?
        private(set) var calls: [Call] = []

        func run(executable: URL, arguments: [String], environment: [String: String], standardInput: Data)
            async throws -> QuickPanelCommandOutput
        {
            lock.lock()
            calls.append(
                Call(executable: executable, arguments: arguments, environment: environment, input: standardInput))
            lock.unlock()
            if let error { throw error }
            return QuickPanelCommandOutput(stdout: Data(), exitStatus: exitStatus)
        }
    }

    /// An executable file standing in for `lu`; the fake runner never starts it.
    private func executable() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lu-\(UUID().uuidString)")
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testKeyGoesOnStdinWithFixedArgvAndNoAutoStart() async throws {
        let runner = FakeRunner()
        let lu = try executable()
        try await LuunaCredentialSharer(executable: lu, runner: runner).shareOpenRouterKey("sk-or-v1-abc123")
        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.executable, lu)
        XCTAssertEqual(call.arguments, ["auth", "set", "OPENROUTER_API_KEY"])
        XCTAssertEqual(call.environment, ["LUUNA_NO_AUTO_START": "1"])
        XCTAssertEqual(String(data: call.input, encoding: .utf8), "sk-or-v1-abc123\n")
        XCTAssertFalse(call.arguments.joined().contains("sk-or"))
    }

    func testKeysLuunaWouldRefuseNeverStartAProcess() async throws {
        let runner = FakeRunner()
        let sharer = try LuunaCredentialSharer(executable: executable(), runner: runner)
        let refused = [
            "", "has space", "quote\"d", "it's", "back\\slash", "tab\tkey", "é", String(repeating: "a", count: 4097),
        ]
        for key in refused {
            do {
                try await sharer.shareOpenRouterKey(key)
                XCTFail("Expected a refusal")
            } catch {
                XCTAssertEqual(error as? LuunaCredentialShareFailure, .invalidKey)
            }
        }
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertTrue(LuunaCredentialSharer.isShareable(String(repeating: "a", count: 4096)))
    }

    func testMissingLuIsNotInstalled() async {
        let runner = FakeRunner()
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)/lu")
        do {
            try await LuunaCredentialSharer(executable: missing, runner: runner).shareOpenRouterKey("sk-or-v1-abc")
            XCTFail("Expected notInstalled")
        } catch {
            XCTAssertEqual(error as? LuunaCredentialShareFailure, .notInstalled)
        }
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testFailedOrUnstartedLuIsReportedWithFixedWording() async throws {
        let runner = FakeRunner()
        let sharer = try LuunaCredentialSharer(executable: executable(), runner: runner)
        runner.exitStatus = 1
        do {
            try await sharer.shareOpenRouterKey("sk-or-v1-abc")
            XCTFail("Expected refused")
        } catch {
            XCTAssertEqual(error as? LuunaCredentialShareFailure, .refused)
        }
        runner.error = QuickPanelCommandError.timedOut
        do {
            try await sharer.shareOpenRouterKey("sk-or-v1-abc")
            XCTFail("Expected unavailable")
        } catch {
            XCTAssertEqual(error as? LuunaCredentialShareFailure, .unavailable)
        }
        for failure in [LuunaCredentialShareFailure.invalidKey, .notInstalled, .refused, .unavailable] {
            XCTAssertFalse(failure.message.contains("sk-or"))
        }
    }
}
