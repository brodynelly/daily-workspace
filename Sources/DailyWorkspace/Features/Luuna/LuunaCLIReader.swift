import DailyCore
import Foundation

/// Only the fixed-argv helper's stdout is decoded. The runner privately retains bounded stderr
/// solely to recognize fixed unauthorized HTTP statuses; no child text is included in errors.
protocol LuunaCommandRunning: Sendable {
    func run(executable: URL, arguments: [String], environment: [String: String]) async throws
        -> QuickPanelCommandOutput
}

extension QuickPanelCommandRunner: LuunaCommandRunning {}

protocol LuunaChunkRunning: Sendable {
    func runStreaming(
        executable: URL, arguments: [String], environment: [String: String],
        onStdout: @escaping @Sendable (Data) -> Void
    ) async throws -> QuickPanelCommandOutput
}

extension QuickPanelCommandRunner: LuunaChunkRunning {}

/// Read-only Luuna runtime access. A connection is captured by the caller from its current Keychain
/// settings; neither the token nor child output is included in errors or logs.
struct LuunaCLIReader: LuunaRuntimeReading {
    static let timeout: TimeInterval = 10
    static let outputLimit = 2 * 1024 * 1024

    private let executable: URL
    private let runner: any LuunaCommandRunning
    private let streamer: any LuunaChunkRunning

    init(
        executable: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/lu"),
        runner: any LuunaCommandRunning = QuickPanelCommandRunner(
            timeout: LuunaCLIReader.timeout, outputLimit: LuunaCLIReader.outputLimit),
        streamer: any LuunaChunkRunning = QuickPanelCommandRunner(
            timeout: LuunaCLIReader.timeout, outputLimit: LuunaCLIReader.outputLimit)
    ) {
        self.executable = executable
        self.runner = runner
        self.streamer = streamer
    }

    func health(_ connection: LuunaConnection) async throws -> LuunaHealth {
        try await read(["health", "--json"], connection)
    }

    func projects(_ connection: LuunaConnection) async throws -> [LuunaProjectRecord] {
        try await read(["projects", "--json"], connection)
    }

    func project(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaProjectView {
        try await read(["project", projectID, "--json"], connection)
    }

    func components(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaComponentStatus {
        try await read(["components", projectID, "--json"], connection)
    }

    func board(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaBoard {
        try await read(["board", "--project", projectID, "--json"], connection)
    }

    func tickets(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaTicketRecord] {
        try Self.refuseComponentVerb(projectID, group: "tickets")
        return try await read(["tickets", projectID, "--json"], connection)
    }

    /// Atlas memory, without `--include-user`: private user memory is never requested.
    func memory(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaMemoryRecord] {
        try Self.refuseComponentVerb(projectID, group: "memory")
        return try await read(["memory", projectID, "--json"], connection)
    }

    func prompts(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaPromptRecord] {
        try Self.refuseComponentVerb(projectID, group: "prompts")
        return try await read(["prompts", projectID, "--json"], connection)
    }

    func intent(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaIntentView {
        try Self.refuseComponentVerb(projectID, group: nil)
        return try await read(["intent-show", projectID, "--json"], connection)
    }

    func intentProposals(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaIntentProposal] {
        try Self.refuseComponentVerb(projectID, group: nil)
        return try await read(["intent-proposals", projectID, "--json"], connection)
    }

    /// The installed `lu` launcher runs `lu <group> <verb> …` for a component verb (`lu prompts sync`, `lu memory
    /// prune`) in the client, on the store of the *current folder*, before it checks `LUUNA_NO_AUTO_START`. A
    /// project ID that is one of those verb words would turn a read into a local component command, some of which
    /// write or commit. Such IDs, and anything that reads as a flag, are refused before a process starts.
    static func refuseComponentVerb(_ projectID: String, group: String?) throws {
        let id = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !id.hasPrefix("-"), id == projectID else {
            throw LuunaReadFailure.refused(LuunaRefusal(status: 0, reason: nil))
        }
        guard let group else { return }
        if componentVerbs[group]?.contains(id.lowercased()) == true {
            throw LuunaReadFailure.refused(LuunaRefusal(status: 0, reason: nil))
        }
    }

    /// The component verb words of each group, from `lu help --all` (2026-12-05).
    static let componentVerbs: [String: Set<String>] = [
        "tickets": [
            "block", "blocked", "breakdown", "claim", "close", "close-ticket", "config", "create", "dep", "doctor",
            "edit", "guard", "import-beads", "init", "issue-templates", "label", "list", "new-issue", "onboard",
            "prime", "query", "ready", "reconcile", "reconcile-all", "reopen-ticket", "search", "setup", "show",
            "show-issue", "source", "stats", "sync", "unblock", "update",
        ],
        "memory": [
            "add", "add-domain", "apply-retention", "archive", "audit", "compact", "config", "correct", "delete",
            "delete-domain", "diff", "doctor", "edit", "export", "forget", "hook", "init", "learn", "list", "move",
            "onboard", "outcome", "prime", "promote", "prune", "query", "rank", "recent", "record", "restore",
            "retention", "search", "set-retention", "setup", "show", "stale", "starter", "status", "sync", "validate",
        ],
        "prompts": [
            "agent", "archive", "bundle", "config", "create", "diff", "doctor", "emit", "history", "import", "init",
            "list", "onboard", "pin", "prime", "query", "render", "resolve", "save", "schema", "show", "skill",
            "stats", "sync", "tree", "unpin", "update", "validate",
        ],
    ]

    /// `lu agent socket --json`: where Luuna's agent host listens, for the Assistant's opt-in Luuna engine. It only
    /// prints a path; like every read here it runs with `LUUNA_NO_AUTO_START=1`.
    func agentSocket(_ connection: LuunaConnection) async throws -> LuunaAgentSocket {
        try await read(["agent", "socket", "--json"], connection)
    }

    func showTicket(_ ticketID: String, _ connection: LuunaConnection) async throws -> LuunaTicketRecord {
        try await read(["show-ticket", ticketID, "--json"], connection)
    }

    func home(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaHome {
        try await read(["home", "--project", projectID, "--json"], connection)
    }

    func homeAll(_ connection: LuunaConnection) async throws -> LuunaHome {
        try await read(["home", "--json"], connection)
    }
    func runs(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaRunRecord] {
        try await read(["runs", "--project", projectID, "--json"], connection)
    }

    func run(_ runID: String, _ connection: LuunaConnection) async throws -> LuunaRunRecord {
        try await read(["run", runID, "--json"], connection)
    }

    func follow(
        _ runID: String, after sequence: Int, _ connection: LuunaConnection,
        onChunk: @escaping @Sendable (Data) -> Void
    ) async throws {
        guard sequence >= 0 else { throw LuunaReadFailure.refused(LuunaRefusal(status: 0, reason: nil)) }
        let arguments = ["follow", runID, "--after", String(sequence), "--json"]
        let output = try await run(arguments, environment: validatedEnvironment(for: connection), onStdout: onChunk)
        try Task.checkCancellation()
        try Self.check(output, command: "follow")
    }

    /// Throws the classified failure of a non-zero exit.
    private static func check(_ output: QuickPanelCommandOutput, command: String) throws {
        guard output.exitStatus != 0 else { return }
        if output.exitStatus == 1 && output.hasUnauthorizedHTTPStatusInStderr {
            throw LuunaReadFailure.unauthorized
        }
        throw classify(output.stdout, exitStatus: output.exitStatus, command: command)
    }

    private func read<Value: Decodable>(_ arguments: [String], _ connection: LuunaConnection) async throws -> Value {
        let environment = try validatedEnvironment(for: connection)
        let output = try await run(arguments, environment: environment)
        try Task.checkCancellation()
        try Self.check(output, command: arguments[0])
        do {
            return try JSONDecoder().decode(Value.self, from: output.stdout)
        } catch {
            throw LuunaReadFailure.undecodable
        }
    }

    /// The environment every `lu` call gets, shared with `LuunaCLIWriter`: the validated loopback origin, the token
    /// and `LUUNA_NO_AUTO_START=1`, so a call never starts or initializes the runtime.
    func validatedEnvironment(for connection: LuunaConnection) throws -> [String: String] {
        // Do not trust an environment setting or bypass the origin parser: the CLI gets exactly this
        // validated loopback address. Its own HTTP client rejects redirects before reusing the token.
        let origin = connection.origin.description
        guard (try? LuunaOrigin(validating: origin)) == connection.origin else {
            throw LuunaReadFailure.unsupported
        }
        guard !connection.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LuunaReadFailure.unauthorized
        }
        guard executable.isFileURL, executable.path.hasPrefix("/") else {
            throw LuunaReadFailure.unsupported
        }
        return ["LUUNA_URL": origin, "LUUNA_API_TOKEN": connection.token, "LUUNA_NO_AUTO_START": "1"]
    }

    /// Runs one `lu` command and logs it (`Log.luuna`): the command word only, never its project or record IDs,
    /// the environment, the token or the response; then the exit status, the time it took and the classified failure.
    private func run(
        _ arguments: [String], environment: [String: String],
        onStdout: (@Sendable (Data) -> Void)? = nil
    ) async throws -> QuickPanelCommandOutput {
        let started = ContinuousClock.now
        let command = arguments.first ?? ""
        do {
            let output = try await spawn(arguments, environment: environment, onStdout: onStdout)
            var failure: LuunaReadFailure?
            do { try Self.check(output, command: command) } catch let error as LuunaReadFailure { failure = error }
            Self.logCall(
                command, exitStatus: output.exitStatus, elapsed: ContinuousClock.now - started, failure: failure)
            return output
        } catch let failure as LuunaReadFailure {
            Self.logCall(command, exitStatus: nil, elapsed: ContinuousClock.now - started, failure: failure)
            throw failure
        }
    }

    /// Starts one fixed-argv `lu` process on this reader's executable and runner (shared with `LuunaCLIWriter`).
    /// Launch failures come back as `LuunaReadFailure`; the output is not checked.
    func spawn(
        _ arguments: [String], environment: [String: String],
        onStdout: (@Sendable (Data) -> Void)?
    ) async throws -> QuickPanelCommandOutput {
        try Task.checkCancellation()
        do {
            if let onStdout {
                return try await streamer.runStreaming(
                    executable: executable, arguments: arguments, environment: environment, onStdout: onStdout)
            }
            return try await runner.run(executable: executable, arguments: arguments, environment: environment)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as QuickPanelCommandError {
            try Task.checkCancellation()
            switch error {
            case .invalidExecutable, .launchFailed: throw LuunaReadFailure.unsupported
            case .invalidArguments: throw LuunaReadFailure.refused(LuunaRefusal(status: 0, reason: nil))
            case .timedOut: throw LuunaReadFailure.unavailable(.timedOut)
            case .outputTooLarge: throw LuunaReadFailure.undecodable
            case .ioFailed, .signaled, .exited: throw LuunaReadFailure.unavailable(.cannotConnect)
            }
        } catch {
            try Task.checkCancellation()
            throw LuunaReadFailure.unavailable(.cannotConnect)
        }
    }

    private static let maximumErrorLength = 4_000
    /// `lu --json` normally prints a single `{ "error": "<Action> refused: ..." }` on exit 1.
    /// Only fixed CLI wording or an HTTP status is used; runtime reasons are never returned to the UI.
    static func classify(_ stdout: Data, exitStatus: Int32, command: String) -> LuunaReadFailure {
        guard exitStatus != 2 else { return .unsupported }
        guard exitStatus == 1,
            let object = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any],
            let message = object["error"] as? String, message.utf16.count <= maximumErrorLength
        else { return .unavailable(.cannotConnect) }
        return classifyMessage(message.lowercased(), command: command)
    }

    private static func classifyMessage(_ text: String, command: String) -> LuunaReadFailure {
        if text.contains("rejected this token") || text.contains("runtime denied this action")
            || text.contains("http 401") || text.contains("http 403")
        {
            return .unauthorized
        }
        if text.contains("runtime did not answer") || text.contains("runtime could not be reached") {
            return .unavailable(.cannotConnect)
        }
        if text.contains("runtime no longer has this record") {
            // The CLI uses the same 404 wording for a missing route and a missing record.
            return missingRecord(command)
        }
        if text.contains("http 405") || text.contains("http 501") { return .unsupported }
        if text.contains("runtime already has four active runs") { return .unavailable(.busy) }
        if text.contains("shutting down") { return .unavailable(.shuttingDown("Runtime is shutting down.")) }
        if let status = httpStatus(in: text) {
            return classifyHTTPStatus(status, command: command)
        }
        return .refused(LuunaRefusal(status: 0, reason: nil))
    }

    private static func classifyHTTPStatus(_ status: Int, command: String) -> LuunaReadFailure {
        switch status {
        case 401, 403: return .unauthorized
        case 404: return missingRecord(command)
        case 405, 501: return .unsupported
        case 429: return .unavailable(.busy)
        case 500...599: return .unavailable(.serverError(status: status))
        default: return .refused(LuunaRefusal(status: status, reason: nil))
        }
    }

    private static func missingRecord(_ command: String) -> LuunaReadFailure {
        isRecordCommand(command) ? .refused(LuunaRefusal(status: 404, reason: nil)) : .unsupported
    }

    private static func isRecordCommand(_ command: String) -> Bool {
        command == "project" || command == "components" || command == "tickets"
            || command == "show-ticket" || command == "run" || command == "memory" || command == "prompts"
            || command == "intent-show" || command == "intent-proposals"
            || command == "create-ticket" || command == "edit-ticket" || command == "close-ticket"
            || command == "reopen-ticket"
    }

    private static func httpStatus(in text: String) -> Int? {
        guard let range = text.range(of: "http "), text[range.upperBound...].count >= 3 else { return nil }
        let digits = text[range.upperBound...].prefix(3)
        guard digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }
}
