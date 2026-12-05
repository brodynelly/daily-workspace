import DailyCore
import Foundation

/// Finds Luuna's agent socket: `lu agent socket --json` through the fixed-argv CLI, which never starts the runtime.
protocol LuunaAgentSocketLocating: Sendable {
    func agentSocket(_ connection: LuunaConnection) async throws -> LuunaAgentSocket
}

extension LuunaCLIReader: LuunaAgentSocketLocating {}

/// Why a Luuna run could not start. Carries no content.
enum LuunaAgentSetupError: Error, Equatable {
    case wrongProvider
    case missingToken
    /// No saved Luuna runtime connection to run `lu agent socket` with.
    case noRuntimeConnection
    /// `lu agent socket` answered with a path that isn't an absolute Unix socket path.
    case unusableSocket
}

/// `hello_ok` listed the models the profile offers, and the chosen one isn't among them. The model id is a setting,
/// never content.
struct LuunaAgentModelError: Error, Equatable {
    let model: String
}

/// The opt-in `luuna` engine: Luuna's shared agent host runs the loop (model calls, round limits, a crash-safe
/// journal sealed with a key only this app holds), and parks at every tool call for the app to run it through
/// `AssistantToolRunner`, so deadlines, result budgets and the `VaultChanges` approval policy apply exactly as in the
/// local loop. Luuna never touches the vault. Wire contract: Luuna agent protocol v1.
///
/// The app talks to the socket directly (owner decision 2026-12-05); finding the socket stays a `lu … --json`
/// read. Which Luuna conversation holds each of the app's conversations, and every tool result already sent, are
/// kept in memory only: a call Luuna re-sends is answered from the stored result, never run twice.
@MainActor
final class LuunaAgentEngine: AssistantRunEngine {
    let credentials: LuunaAgentCredentials
    let connector: any LuunaAgentConnecting
    private let locator: any LuunaAgentSocketLocating
    /// The saved Luuna runtime connection `lu agent socket` runs with; set by `AppModel`.
    var runtimeConnection: @MainActor () -> LuunaConnection? = { nil }
    var clientVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    /// The idempotency key of each submit (tests fix it).
    var makeRequestID: () -> String = { UUID().uuidString.lowercased() }
    /// Reconnects allowed per run after the stream drops.
    var maxReconnects = 2

    private var socketPath: String?
    private var conversations: [UUID: String] = [:]
    /// Tool results already sent, per Luuna conversation, by `call_id`.
    private var answered: [String: [String: ToolRunResult]] = [:]
    /// The cancel a failed or stopped run sends on its way out (tests await it).
    private(set) var abandoning: Task<Void, Never>?
    /// The latest best-effort `delete` of discarded conversations (tests await it).
    private(set) var deletion: Task<Void, Never>?

    init(
        credentials: LuunaAgentCredentials, locator: any LuunaAgentSocketLocating = LuunaCLIReader(),
        connector: any LuunaAgentConnecting = UnixSocketAgentConnector()
    ) {
        self.credentials = credentials
        self.locator = locator
        self.connector = connector
    }

    func run(_ run: AssistantEngineRun, in session: AssistantSession) async throws -> AssistantSession.LoopOutcome {
        let turn = LuunaAgentTurn(engine: self, session: session, run: run)
        do {
            let outcome = try await turn.perform()
            turn.close()
            return outcome
        } catch {
            abandoning = turn.abandon()
            throw Self.agentError(error)
        }
    }

    /// Whether this app session knows Luuna's conversation for `conversation`.
    func knows(_ conversation: UUID) -> Bool { conversations[conversation] != nil }

    func luunaConversation(for conversation: UUID) -> String? { conversations[conversation] }

    func remember(_ conversation: UUID, as luuna: String) {
        conversations[conversation] = luuna
    }

    func forget(_ conversation: UUID) {
        conversations[conversation] = nil
    }

    /// The app no longer needs `conversation` (a cleared chat, a deleted saved chat): forget it and ask Luuna to
    /// delete its copy. Best effort and never awaited by the UI; a failure is logged by code only.
    func discard(_ conversation: UUID) {
        guard let luuna = conversations.removeValue(forKey: conversation) else { return }
        answered[luuna] = nil
        deleteOnHost([luuna])
    }

    /// Every saved chat was deleted: discard every conversation this app session knows, except `kept`.
    func discardAll(except kept: UUID?) {
        let gone = conversations.filter { $0.key != kept }
        for (conversation, luuna) in gone {
            conversations[conversation] = nil
            answered[luuna] = nil
        }
        deleteOnHost(gone.values.sorted())
    }

    private func deleteOnHost(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let previous = deletion
        deletion = Task { @MainActor in
            await previous?.value
            do {
                try await self.delete(ids)
            } catch {
                Log.assistant.error("Luuna conversation delete failed: \(Log.code(error), privacy: .public)")
            }
        }
    }

    /// One connection: `hello`, then a `delete` per conversation. `not_found` counts as deleted.
    private func delete(_ ids: [String]) async throws {
        guard let token = try credentials.token() else { return }
        let sealKey = try credentials.sealKey()
        let connection = try await connector.connect(to: try await socket())
        let client = LuunaAgentClient(connection: connection)
        defer { client.close() }
        let hello = try await client.request(
            .hello(token: token, sealKey: sealKey, clientVersion: clientVersion))
        guard case .helloOK = hello else { throw Self.failure(hello) }
        for id in ids {
            let reply = try await client.request(.delete(conversationID: id))
            if case .error(let code) = reply, code != "not_found" {
                Log.assistant.error("Luuna refused a conversation delete: \(code, privacy: .public)")
            }
        }
    }

    func answer(for callID: String, in luuna: String) -> ToolRunResult? { answered[luuna]?[callID] }

    func store(_ result: ToolRunResult, in luuna: String) {
        answered[luuna, default: [:]][result.call.id] = result
    }

    /// The socket path, read once with `lu agent socket --json` and reused until a connection finds nothing there.
    func socket() async throws -> String {
        if let socketPath { return socketPath }
        guard let connection = runtimeConnection() else { throw LuunaAgentSetupError.noRuntimeConnection }
        let socket = try await locator.agentSocket(connection)
        guard socket.isUsable else { throw LuunaAgentSetupError.unusableSocket }
        socketPath = socket.socket
        return socket.socket
    }

    func forgetSocket() {
        socketPath = nil
    }
}
