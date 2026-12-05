import DailyCore
import Foundation

/// A new ticket as the app sends it: the runtime requires an intent and at least one acceptance criterion.
struct LuunaTicketDraft: Equatable, Sendable {
    let title: String
    let intent: String
    let criteria: [String]
}

/// An edit of an existing ticket: its title and description only (the owner's 2026-12-05 approval). Acceptance
/// criteria are never edited from the app. A nil intent keeps the runtime's (a ticket that never had one).
struct LuunaTicketEdit: Equatable, Sendable {
    let title: String
    let intent: String?
}

/// How a ticket write ended without the record. Each case has fixed app wording; runtime text, titles, intents and
/// reasons never reach it.
enum LuunaWriteFailure: Error, Equatable, Sendable {
    /// Refused by the app before any process started (an ID, project, title, intent, criterion or reason it will not
    /// send). Nothing was written.
    case invalidInput(String)
    /// The ticket changed in Luuna since the app read its revision (HTTP 409). Nothing was written.
    case conflict
    /// A create's idempotency key already made a ticket from different content: an earlier save (whose answer was
    /// lost) created it. Nothing new was written.
    case alreadyCreated
    /// The runtime declined the change, or no longer has the ticket.
    case refused
    /// No token, or the runtime rejected it or denied the change.
    case unauthorized
    /// Nothing answered, or it timed out. The runtime is never started or initialized from the app.
    case unavailable(LuunaUnavailableReason)
    /// This `lu` or runtime does not serve the command.
    case unsupported
    /// Exit 0, but not the ticket record that was asked for.
    case invalidResponse
    /// Cancelled before `lu` answered.
    case interrupted

    /// Whether the runtime may have applied the change anyway, so a refresh is the only way to know.
    var outcomeIsUnknown: Bool {
        switch self {
        case .unavailable(.timedOut), .invalidResponse, .interrupted: return true
        default: return false
        }
    }

    /// The sentence the Board and the popup show.
    func message(origin: LuunaOrigin) -> String {
        switch self {
        case .invalidInput(let text): return text
        case .unauthorized: return "Not saved: " + LuunaStatusWords.describe(.unauthorized, origin: origin).text
        case .unavailable(let reason) where reason != .timedOut:
            return "Not saved: " + LuunaStatusWords.describe(.unavailable(reason), origin: origin).text
        default: return fixedMessage
        }
    }

    private var fixedMessage: String {
        switch self {
        case .conflict: return "Changed in Luuna since you opened it"
        case .alreadyCreated:
            return "Luuna already created this ticket from an earlier save. It is on the board (r refreshes it); "
                + "edit it there with e"
        case .refused: return "Luuna refused the change"
        case .invalidResponse: return "Luuna answered without this ticket; refresh to see whether it changed"
        case .interrupted: return "Interrupted before Luuna answered; refresh to see whether it changed"
        case .unavailable(.timedOut): return "Luuna did not answer in time; refresh to see whether it changed"
        case .unsupported: return "Not saved: this lu does not serve ticket changes"
        case .invalidInput, .unauthorized, .unavailable: return "Not saved"
        }
    }
}

/// Luuna ticket changes, approved by the owner on 2026-12-05 for the Quick Panel Board only. Every other Luuna app
/// write stays declined. Calls throw `LuunaWriteFailure`; a returned record is the runtime's, unchanged.
protocol LuunaTicketWriting: Sendable {
    func createTicket(_ draft: LuunaTicketDraft, projectID: String, key: String, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    func editTicket(_ ticketID: String, _ edit: LuunaTicketEdit, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    func closeTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    func reopenTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
}

/// Ticket writes through the runtime's top-level commands only (`create-ticket`, `edit-ticket`, `close-ticket`,
/// `reopen-ticket`), with the reader's runner, resolved `~/.local/bin/lu`, environment (`LUUNA_NO_AUTO_START=1`) and
/// working directory. Never `lu tickets <verb>`: those are component commands on the current folder's store. Every
/// change carries `--revision` with the revision the app read, so a ticket changed since is a conflict rather than
/// an overwrite. Each value is its own argv element; nothing goes through a shell.
struct LuunaCLIWriter: LuunaTicketWriting {
    /// The runtime's own limits (`luuna-tui` commands.rs, 2026-12-05), checked before a process starts.
    static let titleLimit = 200
    static let intentLimit = 16_000
    static let criterionLimit = 16_000
    static let reasonLimit = 1_000

    private let reader: LuunaCLIReader

    init(reader: LuunaCLIReader = LuunaCLIReader()) {
        self.reader = reader
    }

    func createTicket(_ draft: LuunaTicketDraft, projectID: String, key: String, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        let record = try await write(Self.createArguments(draft, projectID: projectID, key: key), connection)
        guard record.projectID == projectID else { throw LuunaWriteFailure.invalidResponse }
        return record
    }

    func editTicket(_ ticketID: String, _ edit: LuunaTicketEdit, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await write(Self.editArguments(ticketID, edit, revision: revision), connection, expecting: ticketID)
    }

    func closeTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await write(
            Self.statusArguments("close-ticket", ticketID, reason: reason, revision: revision), connection,
            expecting: ticketID)
    }

    func reopenTicket(_ ticketID: String, reason: String?, revision: Int, _ connection: LuunaConnection)
        async throws -> LuunaTicketRecord
    {
        try await write(
            Self.statusArguments("reopen-ticket", ticketID, reason: reason, revision: revision), connection,
            expecting: ticketID)
    }

    // MARK: Arguments

    /// `create-ticket <project> --title T --intent I --criterion C… --key K --json`.
    static func createArguments(_ draft: LuunaTicketDraft, projectID: String, key: String) throws -> [String] {
        try checkIdentifier(projectID)
        try checkIdentifier(key)
        let title = try checkedTitle(draft.title)
        let intent = try checkedIntent(draft.intent)
        guard !intent.isEmpty else { throw LuunaWriteFailure.invalidInput("Write what should change and why.") }
        let criteria = try checkedCriteria(draft.criteria)
        guard !criteria.isEmpty else {
            throw LuunaWriteFailure.invalidInput("Add at least one acceptance criterion under ## Acceptance criteria.")
        }
        return ["create-ticket", projectID, "--title", title, "--intent", intent]
            + criteria.flatMap { ["--criterion", $0] } + ["--key", key, "--json"]
    }

    /// `edit-ticket <id> --title T --intent I --revision N --json`: the title and description only, never
    /// `--criterion` (criteria are not edited from the app). A nil intent, for a ticket that never had one, is left
    /// out, which keeps the runtime's.
    static func editArguments(_ ticketID: String, _ edit: LuunaTicketEdit, revision: Int) throws -> [String] {
        try checkIdentifier(ticketID)
        let revision = try checkedRevision(revision)
        let title = try checkedTitle(edit.title)
        var arguments = ["edit-ticket", ticketID, "--title", title]
        if let intent = try edit.intent.map(checkedIntent) {
            guard !intent.isEmpty else { throw LuunaWriteFailure.invalidInput("Luuna cannot empty a ticket's intent.") }
            arguments += ["--intent", intent]
        }
        return arguments + ["--revision", revision, "--json"]
    }

    /// `close-ticket|reopen-ticket <id> [--reason R] --revision N --json`. An empty reason is left out.
    static func statusArguments(_ verb: String, _ ticketID: String, reason: String?, revision: Int) throws
        -> [String]
    {
        guard verb == "close-ticket" || verb == "reopen-ticket" else {
            throw LuunaWriteFailure.invalidInput("Only close-ticket and reopen-ticket change a ticket's status.")
        }
        try checkIdentifier(ticketID)
        let revision = try checkedRevision(revision)
        var arguments = [verb, ticketID]
        let reason = (reason ?? "").trimmingCharacters(in: .whitespaces)
        if !reason.isEmpty {
            guard !hasLineBreak(reason), reason.utf8.count <= reasonLimit, !isHelpWord(reason), !hasNull(reason)
            else {
                throw LuunaWriteFailure.invalidInput("A reason is one line of at most \(reasonLimit) bytes.")
            }
            arguments += ["--reason", reason]
        }
        return arguments + ["--revision", revision, "--json"]
    }

    // MARK: Checks

    /// A project, ticket or idempotency key: not empty, no whitespace or control characters, not read as a flag,
    /// and not a word `lu` would take as a component verb (`LuunaCLIReader.refuseComponentVerb`).
    static func checkIdentifier(_ value: String) throws {
        let verbs = LuunaCLIReader.componentVerbs.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        guard !value.isEmpty, value.utf8.count <= 256, !value.hasPrefix("-"),
            value.unicodeScalars.allSatisfy({ $0.properties.isWhitespace == false && $0.value >= 0x20 }),
            !value.unicodeScalars.contains(where: { $0.value == 0x7F }),
            !verbs.contains(value.lowercased())
        else { throw LuunaWriteFailure.invalidInput("That ticket or project ID cannot be sent to lu.") }
    }

    private static func checkedTitle(_ title: String) throws -> String {
        let title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw LuunaWriteFailure.invalidInput("A ticket needs a title.") }
        guard !hasLineBreak(title) else { throw LuunaWriteFailure.invalidInput("A ticket title is one line.") }
        guard title.utf8.count <= titleLimit else {
            throw LuunaWriteFailure.invalidInput("A ticket title is at most \(titleLimit) bytes.")
        }
        guard !isHelpWord(title), !hasNull(title) else {
            throw LuunaWriteFailure.invalidInput("That title cannot be sent to lu.")
        }
        return title
    }

    private static func checkedIntent(_ intent: String) throws -> String {
        let intent = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard intent.utf8.count <= intentLimit else {
            throw LuunaWriteFailure.invalidInput("A ticket intent is at most \(intentLimit) bytes.")
        }
        guard !isHelpWord(intent), !hasNull(intent) else {
            throw LuunaWriteFailure.invalidInput("That intent cannot be sent to lu.")
        }
        return intent
    }

    private static func checkedCriteria(_ criteria: [String]) throws -> [String] {
        try criteria.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { criterion in
            guard !hasLineBreak(criterion), criterion.utf8.count <= criterionLimit, !isHelpWord(criterion),
                !hasNull(criterion)
            else { throw LuunaWriteFailure.invalidInput("Each acceptance criterion is one line.") }
            return criterion
        }
    }

    private static func checkedRevision(_ revision: Int) throws -> String {
        guard revision >= 1 else { throw LuunaWriteFailure.invalidInput("The ticket's revision is unknown.") }
        return String(revision)
    }

    private static func hasLineBreak(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.newlines.contains($0) }
    }

    private static func hasNull(_ text: String) -> Bool { text.unicodeScalars.contains { $0.value == 0 } }

    /// `lu` prints help, and writes nothing, when any argument is exactly one of these.
    private static func isHelpWord(_ text: String) -> Bool { text == "--help" || text == "-h" }

    // MARK: Running

    private func write(_ arguments: [String], _ connection: LuunaConnection, expecting ticketID: String? = nil)
        async throws -> LuunaTicketRecord
    {
        let command = arguments[0]
        let environment: [String: String]
        do {
            environment = try reader.validatedEnvironment(for: connection)
        } catch let failure as LuunaReadFailure {
            throw Self.writeFailure(failure)
        }
        let started = ContinuousClock.now
        var exitStatus: Int32?
        do {
            let output: QuickPanelCommandOutput
            do {
                output = try await reader.spawn(arguments, environment: environment, onStdout: nil)
            } catch is CancellationError {
                throw LuunaWriteFailure.interrupted
            } catch let failure as LuunaReadFailure {
                throw Self.writeFailure(failure)
            }
            exitStatus = output.exitStatus
            // No cancellation check here: the process has finished, so what it reported is what happened.
            let record = try Self.record(from: output, command: command, expecting: ticketID)
            Self.logCall(command, exitStatus: exitStatus, elapsed: ContinuousClock.now - started, failure: nil)
            return record
        } catch let failure as LuunaWriteFailure {
            Self.logCall(command, exitStatus: exitStatus, elapsed: ContinuousClock.now - started, failure: failure)
            throw failure
        }
    }

    /// The runtime's record from `--json` output, decoded tolerantly (the `show-ticket` shape) and checked against
    /// the ticket the command named.
    static func record(from output: QuickPanelCommandOutput, command: String, expecting ticketID: String?) throws
        -> LuunaTicketRecord
    {
        guard output.exitStatus == 0 else { throw failure(of: output, command: command) }
        guard let record = try? JSONDecoder().decode(LuunaTicketRecord.self, from: output.stdout),
            ticketID == nil || record.id == ticketID
        else { throw LuunaWriteFailure.invalidResponse }
        return record
    }

    /// A non-zero exit as a write failure. `lu --json` prints `{"error": "<Action> refused: <reason> …"}` on exit 1;
    /// only fixed wording is matched and none of it is kept.
    static func failure(of output: QuickPanelCommandOutput, command: String) -> LuunaWriteFailure {
        if output.exitStatus == 1 && output.hasUnauthorizedHTTPStatusInStderr { return .unauthorized }
        if output.exitStatus == 1, let message = errorMessage(output.stdout) {
            if command == "create-ticket" {
                // The runtime's 409 `idempotency key K was already used for different ticket content`.
                if message.contains("idempotency key") && message.contains("already used for different ticket content")
                {
                    return .alreadyCreated
                }
            } else if message.contains("revision conflict")
                || message.contains("the run state changed or another session is active")
            {
                // The runtime's 409 `revision conflict: expected N, current M`, or the CLI's own 409 sentence when
                // the runtime's reason did not pass its checks.
                return .conflict
            }
        }
        return writeFailure(LuunaCLIReader.classify(output.stdout, exitStatus: output.exitStatus, command: command))
    }

    /// The lowercased `{"error": …}` of `lu --json`, only to match fixed wording; none of it is kept.
    private static func errorMessage(_ stdout: Data) -> String? {
        guard stdout.count <= 8_192,
            let object = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any]
        else { return nil }
        return (object["error"] as? String)?.lowercased()
    }

    private static func writeFailure(_ failure: LuunaReadFailure) -> LuunaWriteFailure {
        switch failure {
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .unavailable(let reason): return .unavailable(reason)
        case .refused: return .refused
        case .undecodable: return .invalidResponse
        }
    }

    /// One write as a log line (`Log.luuna`): the command word, exit status, time and failure kind only; never an
    /// ID, title, intent, criterion, reason, the environment or the runtime's output.
    static func callSummary(_ command: String, exitStatus: Int32?, elapsed: Duration, failure: LuunaWriteFailure?)
        -> String
    {
        let milliseconds = Int(
            elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        let exit = exitStatus.map { "exit \($0)" } ?? "no exit"
        let reason = failure.map { " (\(failureLabel($0)))" } ?? ""
        return "lu \(command): \(exit)\(reason) in \(milliseconds) ms"
    }

    private static func failureLabel(_ failure: LuunaWriteFailure) -> String {
        switch failure {
        case .invalidInput: return "refused before start"
        case .conflict: return "revision conflict"
        case .alreadyCreated: return "idempotency key already used"
        case .refused: return "refused"
        case .invalidResponse: return "invalid response"
        case .interrupted: return "interrupted"
        case .unauthorized: return LuunaCLIReader.failureLabel(.unauthorized)
        case .unavailable(let reason): return LuunaCLIReader.failureLabel(.unavailable(reason))
        case .unsupported: return LuunaCLIReader.failureLabel(.unsupported)
        }
    }

    private static func logCall(
        _ command: String, exitStatus: Int32?, elapsed: Duration, failure: LuunaWriteFailure?
    ) {
        let line = callSummary(command, exitStatus: exitStatus, elapsed: elapsed, failure: failure)
        if failure == nil {
            Log.luuna.info("\(line, privacy: .public)")
        } else {
            Log.luuna.error("\(line, privacy: .public)")
        }
    }
}

extension LuunaCLIReader {
    /// The writer on this reader's executable and runner.
    var ticketWriter: LuunaCLIWriter { LuunaCLIWriter(reader: self) }
}
