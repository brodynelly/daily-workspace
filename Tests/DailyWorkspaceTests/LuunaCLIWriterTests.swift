import DailyCore
import Foundation
import XCTest

@testable import DailyWorkspace

/// Records each `lu` invocation and answers from a script; it never starts a process.
private final class LuunaWriteSpy: LuunaCommandRunning, @unchecked Sendable {
    struct Call {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    let reply: @Sendable ([String]) async throws -> QuickPanelCommandOutput

    init(reply: @escaping @Sendable ([String]) async throws -> QuickPanelCommandOutput) {
        self.reply = reply
    }

    var calls: [Call] { lock.withLock { recorded } }

    func run(executable: URL, arguments: [String], environment: [String: String]) async throws
        -> QuickPanelCommandOutput
    {
        lock.withLock { recorded.append(Call(executable: executable, arguments: arguments, environment: environment)) }
        return try await reply(arguments)
    }
}

final class LuunaCLIWriterTests: XCTestCase {
    private let executable = URL(fileURLWithPath: "/Users/fixture/.local/bin/lu")
    private let connection = LuunaConnection(origin: .standard, token: "keychain-token")

    private static func record(_ id: String, revision: Int, status: String? = nil) -> Data {
        let status = status.map { #","status":"\#($0)""# } ?? ""
        return Data(
            #"{"id":"\#(id)","project_id":"daily-workspace","revision":\#(revision),"title":"Title","intent":"Why","acceptance_criteria":["Done"],"future_field":{"kept":true}\#(status)}"#
                .utf8)
    }

    private func writer(_ spy: LuunaWriteSpy) -> LuunaCLIWriter {
        LuunaCLIReader(executable: executable, runner: spy).ticketWriter
    }

    private static func refused(_ message: String) -> QuickPanelCommandOutput {
        let body = try? JSONSerialization.data(withJSONObject: ["error": message])
        return QuickPanelCommandOutput(stdout: body ?? Data(), exitStatus: 1)
    }

    func testEachCommandIsTheTopLevelRuntimeVerbWithItsRevisionAndExactArgv() async throws {
        let spy = LuunaWriteSpy { argv in
            switch argv[0] {
            case "create-ticket": QuickPanelCommandOutput(stdout: Self.record("tkt_new", revision: 1), exitStatus: 0)
            case "edit-ticket": QuickPanelCommandOutput(stdout: Self.record("tkt_1", revision: 4), exitStatus: 0)
            case "close-ticket":
                QuickPanelCommandOutput(stdout: Self.record("tkt_1", revision: 5, status: "closed"), exitStatus: 0)
            default: QuickPanelCommandOutput(stdout: Self.record("tkt_1", revision: 6, status: "open"), exitStatus: 0)
            }
        }
        let writer = writer(spy)
        let shellText = "$(rm -rf ~); `touch x` | & \"quoted\" -dash"
        let created = try await writer.createTicket(
            LuunaTicketDraft(title: "  New \(shellText)  ", intent: "- first\n- second", criteria: ["One", " Two "]),
            projectID: "daily-workspace", key: "6f1c0d2e-key", connection)
        let edited = try await writer.editTicket(
            "tkt_1", LuunaTicketEdit(title: "Edited", intent: "Why now"), revision: 3, connection)
        let closed = try await writer.closeTicket("tkt_1", reason: nil, revision: 4, connection)
        let reopened = try await writer.reopenTicket("tkt_1", reason: " Not done yet ", revision: 5, connection)

        XCTAssertEqual(created.id, "tkt_new")
        XCTAssertEqual(edited.revision, 4)
        XCTAssertEqual(closed.status?.rawValue, "closed")
        XCTAssertEqual(reopened.revision, 6)
        XCTAssertEqual(edited.rawFields["future_field"], .object(["kept": .bool(true)]), "The record is unchanged")
        XCTAssertEqual(
            spy.calls.map(\.arguments),
            [
                [
                    "create-ticket", "daily-workspace", "--title", "New \(shellText)", "--intent", "- first\n- second",
                    "--criterion", "One", "--criterion", "Two", "--key", "6f1c0d2e-key", "--json",
                ],
                ["edit-ticket", "tkt_1", "--title", "Edited", "--intent", "Why now", "--revision", "3", "--json"],
                ["close-ticket", "tkt_1", "--revision", "4", "--json"],
                ["reopen-ticket", "tkt_1", "--reason", "Not done yet", "--revision", "5", "--json"],
            ])
        for call in spy.calls {
            XCTAssertEqual(call.executable, executable, "The resolved lu, never a shell")
            XCTAssertEqual(
                call.environment,
                [
                    "LUUNA_URL": LuunaOrigin.standard.description, "LUUNA_API_TOKEN": "keychain-token",
                    "LUUNA_NO_AUTO_START": "1",
                ])
            XCTAssertNotEqual(call.arguments.first, "tickets", "Never the component group")
            XCTAssertFalse(call.arguments.contains("keychain-token"))
        }
    }

    /// An edit sends the title and intent only: a criteria list typed into the intent is part of the intent, and
    /// `--criterion` is never sent (criteria are not edited from the app).
    func testAnEditNeverSendsCriteria() throws {
        let text = "Why now\n\n## Acceptance criteria\n\n- One\n- Two"
        let arguments = try LuunaCLIWriter.editArguments(
            "tkt_1", LuunaTicketEdit(title: "T", intent: text), revision: 2)
        XCTAssertEqual(
            arguments, ["edit-ticket", "tkt_1", "--title", "T", "--intent", text, "--revision", "2", "--json"])
        XCTAssertFalse(arguments.contains("--criterion"))
        XCTAssertEqual(
            try LuunaCLIWriter.editArguments("tkt_1", LuunaTicketEdit(title: "T", intent: nil), revision: 2),
            ["edit-ticket", "tkt_1", "--title", "T", "--revision", "2", "--json"],
            "A nil intent keeps the runtime's")
    }

    func testBadIDsAndValuesAreRefusedBeforeAnyProcessStarts() async {
        let spy = LuunaWriteSpy { _ in
            XCTFail("No process may start")
            throw QuickPanelCommandError.invalidArguments
        }
        let writer = writer(spy)
        let good = LuunaTicketDraft(title: "Title", intent: "Intent", criteria: ["Done"])
        let edit = LuunaTicketEdit(title: "Title", intent: "Intent")
        for id in ["", " tkt", "-x", "--help", "a b", "tkt\n1", "tkt\t1", "close", "List", "sync", "prime"] {
            await assertInvalid { _ = try await writer.editTicket(id, edit, revision: 1, self.connection) }
            await assertInvalid { _ = try await writer.closeTicket(id, reason: nil, revision: 1, self.connection) }
            await assertInvalid { _ = try await writer.createTicket(good, projectID: id, key: "k", self.connection) }
        }
        let long = String(repeating: "é", count: 101)
        for title in ["", "   ", "Two\nlines", "Two\u{2028}lines", "--help", "-h", long] {
            let edit = LuunaTicketEdit(title: title, intent: "Intent")
            await assertInvalid { _ = try await writer.editTicket("tkt_1", edit, revision: 1, self.connection) }
            let draft = LuunaTicketDraft(title: title, intent: "Intent", criteria: ["Done"])
            await assertInvalid {
                _ = try await writer.createTicket(draft, projectID: "p", key: "k", self.connection)
            }
        }
        await assertInvalid {
            _ = try await writer.createTicket(
                LuunaTicketDraft(title: "T", intent: "I", criteria: []), projectID: "p", key: "k", self.connection)
        }
        await assertInvalid {
            _ = try await writer.createTicket(
                LuunaTicketDraft(title: "T", intent: " \n", criteria: ["c"]), projectID: "p", key: "k",
                self.connection)
        }
        await assertInvalid {
            _ = try await writer.editTicket(
                "tkt_1", LuunaTicketEdit(title: "T", intent: " \n"), revision: 1, self.connection)
        }
        for reason in ["one\ntwo", String(repeating: "x", count: 1_001), "--help"] {
            await assertInvalid {
                _ = try await writer.closeTicket("tkt_1", reason: reason, revision: 1, self.connection)
            }
        }
        await assertInvalid { _ = try await writer.closeTicket("tkt_1", reason: nil, revision: 0, self.connection) }
        await assertInvalid { _ = try await writer.reopenTicket("tkt_1", reason: nil, revision: -1, self.connection) }
        XCTAssertThrowsError(try LuunaCLIWriter.statusArguments("tickets", "tkt_1", reason: nil, revision: 1))
        XCTAssertNoThrow(
            try LuunaCLIWriter.statusArguments(
                "close-ticket", "tkt_1", reason: String(repeating: "x", count: 1_000), revision: 1))
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testMissingTokenAndUnsupportedOriginNeverSpawn() async throws {
        let spy = LuunaWriteSpy { _ in
            XCTFail("No process may start")
            throw QuickPanelCommandError.invalidArguments
        }
        let draft = LuunaTicketEdit(title: "T", intent: "I")
        do {
            _ = try await writer(spy).editTicket(
                "tkt_1", draft, revision: 1, LuunaConnection(origin: .standard, token: "  "))
            XCTFail("A blank token must not write")
        } catch {
            XCTAssertEqual(error as? LuunaWriteFailure, .unauthorized)
        }
        let relative = LuunaCLIReader(executable: URL(string: "lu")!, runner: spy).ticketWriter
        do {
            _ = try await relative.editTicket("tkt_1", draft, revision: 1, connection)
            XCTFail("A relative executable must not run")
        } catch {
            XCTAssertEqual(error as? LuunaWriteFailure, .unsupported)
        }
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testRevisionConflictAndOtherOutcomesStayDistinct() async {
        let cases: [(QuickPanelCommandOutput, LuunaWriteFailure)] = [
            (
                Self.refused(
                    "Ticket edit refused: revision conflict: expected 3, current 4 The record changed since this panel read it."
                ),
                .conflict
            ),
            (
                Self.refused(
                    "Ticket closing refused: The run state changed or another session is active. Refresh and try again."
                ), .conflict
            ),
            (
                Self.refused(
                    "Ticket edit refused: The service rejected this token. Reconnect using its current token."),
                .unauthorized
            ),
            (QuickPanelCommandOutput(stdout: Data(), exitStatus: 1, stderr: Data("lu: HTTP 401".utf8)), .unauthorized),
            (Self.refused("Ticket edit refused: The runtime denied this action."), .unauthorized),
            (Self.refused("Ticket edit refused: The runtime no longer has this record. Refresh the panel."), .refused),
            (Self.refused("Ticket edit refused: enable components before editing Missions tickets"), .refused),
            (
                Self.refused("Ticket edit refused: The runtime did not answer. Start the service."),
                .unavailable(.cannotConnect)
            ),
            (
                QuickPanelCommandOutput(
                    stdout: Data(), exitStatus: 1,
                    stderr: Data("Luuna: Luuna runtime is not running; start it explicitly before reading.".utf8)),
                .unavailable(.cannotConnect)
            ),
            (QuickPanelCommandOutput(stdout: Data("usage".utf8), exitStatus: 2), .unsupported),
            (QuickPanelCommandOutput(stdout: Self.record("tkt_other", revision: 4), exitStatus: 0), .invalidResponse),
            (QuickPanelCommandOutput(stdout: Data("Usage: lu edit-ticket".utf8), exitStatus: 0), .invalidResponse),
        ]
        for (output, expected) in cases {
            let spy = LuunaWriteSpy { _ in output }
            do {
                _ = try await writer(spy).editTicket(
                    "tkt_1", LuunaTicketEdit(title: "T", intent: "I"), revision: 3, connection)
                XCTFail("Expected \(expected)")
            } catch {
                XCTAssertEqual(error as? LuunaWriteFailure, expected, "\(output.exitStatus)")
            }
        }
        let timeout = LuunaWriteSpy { _ in throw QuickPanelCommandError.timedOut }
        do {
            _ = try await writer(timeout).closeTicket("tkt_1", reason: nil, revision: 3, connection)
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertEqual(error as? LuunaWriteFailure, .unavailable(.timedOut))
            XCTAssertTrue((error as? LuunaWriteFailure)?.outcomeIsUnknown == true)
        }
        XCTAssertEqual(LuunaWriteFailure.conflict.message(origin: .standard), "Changed in Luuna since you opened it")
        XCTAssertFalse(LuunaWriteFailure.conflict.outcomeIsUnknown)
    }

    /// A create retried with other text after an unknown outcome reuses the document's key; the runtime's 409 says
    /// the ticket already exists, which is told apart from a plain refusal (and only for a create).
    func testACreateWhoseKeyWasAlreadyUsedSaysTheTicketExists() async {
        let reused = Self.refused(
            "Ticket creation refused: idempotency key 6f1c0d2e-key was already used for different ticket content")
        let draft = LuunaTicketDraft(title: "T", intent: "I", criteria: ["c"])
        do {
            _ = try await writer(LuunaWriteSpy { _ in reused }).createTicket(
                draft, projectID: "daily-workspace", key: "6f1c0d2e-key", connection)
            XCTFail("Expected alreadyCreated")
        } catch {
            XCTAssertEqual(error as? LuunaWriteFailure, .alreadyCreated)
        }
        do {
            _ = try await writer(LuunaWriteSpy { _ in reused }).editTicket(
                "tkt_1", LuunaTicketEdit(title: "T", intent: "I"), revision: 3, connection)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertNotEqual(error as? LuunaWriteFailure, .alreadyCreated)
        }
        let failure = LuunaWriteFailure.alreadyCreated
        XCTAssertFalse(failure.outcomeIsUnknown)
        XCTAssertTrue(failure.message(origin: .standard).hasPrefix("Luuna already created this ticket"))
        XCTAssertEqual(
            LuunaCLIWriter.callSummary("create-ticket", exitStatus: 1, elapsed: .milliseconds(5), failure: failure),
            "lu create-ticket: exit 1 (idempotency key already used) in 5 ms")
    }

    /// The log line names the command and outcome only: never an ID, title, intent, reason or the token.
    func testLogLinesCarryNoTicketText() {
        let line = LuunaCLIWriter.callSummary(
            "edit-ticket", exitStatus: 1, elapsed: .milliseconds(84), failure: .conflict)
        XCTAssertEqual(line, "lu edit-ticket: exit 1 (revision conflict) in 84 ms")
        XCTAssertEqual(
            LuunaCLIWriter.callSummary(
                "close-ticket", exitStatus: nil, elapsed: .seconds(10), failure: .unavailable(.timedOut)),
            "lu close-ticket: no exit (timed out) in 10000 ms")
    }

    private func assertInvalid(
        _ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected a refusal before any process", file: file, line: line)
        } catch {
            guard case .invalidInput? = error as? LuunaWriteFailure else {
                return XCTFail("Expected invalidInput, got \(error)", file: file, line: line)
            }
        }
    }
}
