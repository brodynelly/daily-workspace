import DailyCore
import Foundation

/// Finds Luuna's agent socket: `lu agent socket --json` through the fixed-argv CLI, which never starts the runtime.
protocol LuunaAgentSocketLocating: Sendable {
    func agentSocket(_ connection: LuunaConnection) async throws -> LuunaAgentSocket
}

extension LuunaCLIReader: LuunaAgentSocketLocating {}

/// Why a Luuna run could not start. Carries no content.
enum LuunaAgentSetupError: Error, Equatable {
    /// OpenRouter is selected, and this Luuna's agent host predates it (no `hello_ok.providers`, amendment A13).
    case openRouterUnsupported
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

    /// The socket `lu agent socket` gave, with the runtime connection it was read for.
    private var socketCache: (connection: LuunaConnection, path: String)?
    private var conversations: [UUID: String] = [:]
    /// Notes for the next question of a chat whose Luuna copy was dropped by `dropAfterFailedChange`.
    private var carriedNotices: [UUID: String] = [:]
    /// Chats whose stopped or failed turn changed something and whose `cancel {keep_partial}` Luuna has not yet
    /// confirmed, with the note to carry if it never is.
    private var unconfirmedPartials: [UUID: (luuna: String, notice: String)] = [:]
    /// Tool results already sent, per Luuna conversation, by `call_id`.
    private var answered: [String: [String: ToolRunResult]] = [:]
    /// The cancel a failed or stopped run sends on its way out (tests await it).
    private(set) var abandoning: Task<Void, Never>?
    /// A conversation-level cancel must finish before another turn can submit to the same conversation.
    private var pendingAbandons: [UUID: Task<Void, Never>] = [:]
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
        await pendingAbandons[turn.key]?.value
        try Task.checkCancellation()
        // The last turn of this chat changed something and Luuna never confirmed keeping that part (the connection
        // died or the cancel timed out): its copy may have dropped the change, so it is discarded and the
        // change is named in the next question, as after a failed turn.
        if let notice = unconfirmedPartials.removeValue(forKey: turn.key)?.notice {
            discard(turn.key)
            carriedNotices[turn.key] = notice
        }
        do {
            let outcome = try await turn.perform()
            turn.close()
            // The turn that carried a notice is now part of what Luuna replays.
            carriedNotices[turn.key] = nil
            return outcome
        } catch {
            abandoning = turn.abandon()
            if turn.finished, turn.outcome.changedSomething { dropAfterFailedChange(turn) }
            throw Self.agentError(error)
        }
    }

    func scheduleAbandon(for key: UUID, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let task = Task { @MainActor in
            await work()
            pendingAbandons[key] = nil
        }
        pendingAbandons[key] = task
        return task
    }

    /// Luuna ended the turn itself (failed, stopped or cancelled there) after a tool had changed the vault or
    /// memory. Luuna leaves such a turn out of what it replays, while the app keeps its completed part
    /// (`AssistantSession.keepPartial`), so the model would no longer know the change happened and a retry could
    /// repeat it. Luuna's copy is discarded instead, and the next question in this chat starts a new Luuna
    /// conversation whose first message names the changes.
    private func dropAfterFailedChange(_ turn: LuunaAgentTurn) {
        let notice = notice(for: turn)
        discard(turn.key)
        carriedNotices[turn.key] = notice
    }

    /// The note naming `turn`'s changes, after any note the turn itself carried and Luuna has now dropped with it.
    private func notice(for turn: LuunaAgentTurn) -> String {
        [carriedNotices[turn.key], Self.carriedNotice(turn.outcome.toolCalls)].compactMap { $0 }
            .joined(separator: "\n\n")
    }

    /// `abandon` is about to ask Luuna to keep a turn's completed part; until it confirms, the chat counts as one
    /// whose Luuna copy may have lost the change.
    func expectPartialCancel(_ turn: LuunaAgentTurn) {
        unconfirmedPartials[turn.key] = (turn.conversationID, notice(for: turn))
    }

    /// Luuna kept the completed part of the turn abandoned in `luuna`, and with it any notice the turn carried. A
    /// confirmation that arrives after the chat moved on (its next question already let `luuna` go) changes nothing.
    func confirmPartialCancel(_ conversation: UUID, in luuna: String) {
        guard unconfirmedPartials[conversation]?.luuna == luuna else { return }
        unconfirmedPartials[conversation] = nil
        carriedNotices[conversation] = nil
    }

    /// The note for the next question after `dropAfterFailedChange`, until a turn carrying it is kept by Luuna (it
    /// finishes, or Luuna confirms keeping its completed part).
    func carriedNotice(for conversation: UUID) -> String? { carriedNotices[conversation] }

    static func carriedNotice(_ calls: [AssistantToolCall]) -> String {
        let changes = calls.filter { !$0.isError && AssistantTool(rawValue: $0.name)?.isReadOnly == false }
            .map { call in
                let paths = call.citations.map(\.value)
                return paths.isEmpty ? call.name : "\(call.name) (\(paths.joined(separator: ", ")))"
            }
        return "<earlier_answer_failed>\nAn earlier answer in this chat stopped with an error after these tool calls "
            + "had already run: \(changes.joined(separator: "; ")). The earlier conversation could not be carried "
            + "over. Changes marked applied are in the vault and the rest are waiting for review: read the notes "
            + "again before changing them, and don't repeat a change that is already there.\n</earlier_answer_failed>"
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
    func discard(_ conversation: UUID, preservingNotice: Bool = false) {
        if !preservingNotice { carriedNotices[conversation] = nil }
        guard let luuna = conversations.removeValue(forKey: conversation) else { return }
        answered[luuna] = nil
        deleteOnHost([luuna])
    }

    /// Every saved chat was deleted: discard every conversation this app session knows, except `kept`, and ask Luuna
    /// to delete every other conversation of this app's profile, including copies from earlier launches (A11).
    func discardAll(except kept: UUID?) {
        let gone = conversations.filter { $0.key != kept }
        carriedNotices = carriedNotices.filter { $0.key == kept }
        unconfirmedPartials = unconfirmedPartials.filter { $0.key == kept }
        for (conversation, luuna) in gone {
            conversations[conversation] = nil
            answered[luuna] = nil
        }
        let keep = kept.flatMap { conversations[$0] }.map { [$0] } ?? []
        schedule { try await self.deleteAll(keep: keep, known: gone.values.sorted()) }
    }

    private func deleteOnHost(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        schedule { try await self.delete(ids) }
    }

    /// Run `work` after any earlier delete; a failure is logged by code only.
    private func schedule(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = deletion
        deletion = Task { @MainActor in
            await previous?.value
            do {
                try await work()
            } catch {
                Log.assistant.error("Luuna conversation delete failed: \(Log.code(error), privacy: .public)")
            }
        }
    }

    /// A `hello`ed connection for deleting; nil when no token is saved.
    private func deletingClient() async throws -> LuunaAgentClient? {
        guard let token = try credentials.token() else { return nil }
        let sealKey = try credentials.sealKey()
        let connection = try await connector.connect(to: try await socket())
        let client = LuunaAgentClient(connection: connection)
        let hello = try await client.request(
            .hello(token: token, sealKey: sealKey, clientVersion: clientVersion))
        guard case .helloOK = hello else {
            client.close()
            throw Self.failure(hello)
        }
        return client
    }

    /// One connection: `hello`, then a `delete` per conversation. `not_found` counts as deleted.
    private func delete(_ ids: [String]) async throws {
        guard let client = try await deletingClient() else { return }
        defer { client.close() }
        try await delete(ids, on: client)
    }

    private func delete(_ ids: [String], on client: LuunaAgentClient) async throws {
        for id in ids {
            let reply = try await client.request(.delete(conversationID: id))
            if case .error(let code) = reply, code != "not_found" {
                Log.assistant.error("Luuna refused a conversation delete: \(code, privacy: .public)")
            }
        }
    }

    /// `delete_all` keeping `keep`; a host that predates it (`unknown_type`) gets a `delete` per `known` id instead.
    private func deleteAll(keep: [String], known: [String]) async throws {
        guard let client = try await deletingClient() else { return }
        defer { client.close() }
        let reply = try await client.request(.deleteAll(keep: keep))
        switch reply {
        case .deleted: return
        case .error(code: "unknown_type"): try await delete(known, on: client)
        default: throw Self.failure(reply)
        }
    }

    func answer(for callID: String, in luuna: String) -> ToolRunResult? { answered[luuna]?[callID] }

    func store(_ result: ToolRunResult, in luuna: String) {
        answered[luuna, default: [:]][result.call.id] = result
    }

    /// The socket path, read with `lu agent socket --json` and reused while the runtime connection stays the same,
    /// until a connection finds nothing there. A path read for a connection that changed meanwhile is not used.
    func socket() async throws -> String {
        for _ in 0..<3 {
            guard let connection = runtimeConnection() else { throw LuunaAgentSetupError.noRuntimeConnection }
            if let socketCache, socketCache.connection == connection { return socketCache.path }
            let socket = try await locator.agentSocket(connection)
            guard socket.isUsable else { throw LuunaAgentSetupError.unusableSocket }
            guard runtimeConnection() == connection else { continue }
            socketCache = (connection, socket.socket)
            return socket.socket
        }
        throw LuunaAgentSetupError.noRuntimeConnection
    }

    func forgetSocket() {
        socketCache = nil
    }
}
