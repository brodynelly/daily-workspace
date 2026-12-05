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
            turn.abandon()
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
