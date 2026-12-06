import DailyCore
import Foundation

/// Whether the selected provider has an API key in the Keychain, and, with the Luuna engine, whether Luuna's agent
/// token is saved. The secrets themselves are never kept here: `AssistantSession` reads its provider-specific entry
/// for each request, and the Luuna engine reads its token per run.
@MainActor
final class AssistantKey: ObservableObject {
    @Published private(set) var isSaved = false
    /// Whether Luuna's agent token is saved; read while the engine is `luuna`.
    @Published private(set) var agentTokenSaved = false
    /// Why the Keychain could not be read; nil after a successful read.
    @Published private(set) var readError: String?
    @Published private(set) var isChecking = false

    private let store: APIKeyStore
    private let openRouterStore: APIKeyStore
    private let backgroundReads: Bool
    private let deferInitialRead: Bool
    private var hasStartedRead = false
    private var refreshGeneration = 0
    private var agentTokenGeneration = 0
    private var provider: AssistantProvider = .anthropic
    /// The engine Settings chose: it decides which credential `canAsk` needs.
    @Published private(set) var engine = AssistantEngine.local
    /// Where Luuna's agent token is kept (`LuunaAgentCredentials.tokenAccount`); nil where it isn't wired.
    private let agentTokenStore: APIKeyStore?

    init(
        store: APIKeyStore, backgroundReads: Bool = false, deferInitialRead: Bool = false,
        openRouterStore: APIKeyStore = KeychainAPIKeyStore(service: AssistantSession.openRouterKeyService),
        agentTokenStore: APIKeyStore? = nil
    ) {
        self.store = store
        self.openRouterStore = openRouterStore
        self.agentTokenStore = agentTokenStore
        self.backgroundReads = backgroundReads
        self.deferInitialRead = deferInitialRead
        if deferInitialRead {
            isChecking = true
        } else {
            refresh()
        }
    }

    func setProvider(_ selected: AssistantProvider) {
        guard provider != selected else { return }
        provider = selected
        refreshGeneration += 1
        isChecking = false
        isSaved = false
        readError = nil
        if !deferInitialRead || hasStartedRead { refresh() } else { isChecking = true }
    }

    private var currentStore: APIKeyStore { provider == .anthropic ? store : openRouterStore }

    /// Whether a question can be sent: the selected provider's key on the local engine, Luuna's agent token on the
    /// `luuna` engine (which asks with Luuna's own provider key, never the app's).
    var canAsk: Bool { engine == .luuna ? agentTokenSaved : isSaved }

    func setEngine(_ selected: AssistantEngine) {
        if engine != selected { engine = selected }
        refreshAgentToken()
    }

    /// Read whether Luuna's agent token is saved. Only while the engine is `luuna`, so the local engine never
    /// touches the Luuna Keychain service. With background reads the Keychain is read off the main actor, and a
    /// result that a newer read or engine change superseded is dropped.
    func refreshAgentToken() {
        agentTokenGeneration += 1
        guard engine == .luuna, let agentTokenStore else {
            agentTokenSaved = false
            return
        }
        guard backgroundReads else {
            agentTokenSaved = Self.agentTokenSaved(in: agentTokenStore)
            return
        }
        let generation = agentTokenGeneration
        Task.detached { [weak self] in
            let saved = Self.agentTokenSaved(in: agentTokenStore)
            await self?.finishAgentTokenRefresh(generation: generation, saved: saved)
        }
    }

    private func finishAgentTokenRefresh(generation: Int, saved: Bool) {
        guard agentTokenGeneration == generation, engine == .luuna else { return }
        agentTokenSaved = saved
    }

    private nonisolated static func agentTokenSaved(in store: APIKeyStore) -> Bool {
        do {
            let token = try store.read()?.trimmingCharacters(in: .whitespacesAndNewlines)
            return token?.isEmpty == false
        } catch {
            Log.assistant.error("Luuna agent token could not be read: \(Log.code(error), privacy: .public)")
            return false
        }
    }

    func refresh() {
        refreshAgentToken()
        let readStarted = hasStartedRead
        hasStartedRead = true
        guard backgroundReads else {
            do {
                let key = try currentStore.read()?.trimmingCharacters(in: .whitespacesAndNewlines)
                isSaved = key?.isEmpty == false
                readError = nil
            } catch {
                Log.assistant.error("Assistant key could not be read: \(Log.code(error), privacy: .public)")
                readError = "The Keychain could not be read: \(error.localizedDescription)"
            }
            return
        }
        guard !isChecking || !readStarted else { return }
        isChecking = true
        refreshGeneration += 1
        let generation = refreshGeneration
        let store = currentStore
        Task.detached { [weak self] in
            let saved: Bool
            let failure: String?
            do {
                let key = try store.read()?.trimmingCharacters(in: .whitespacesAndNewlines)
                saved = key?.isEmpty == false
                failure = nil
            } catch {
                saved = false
                failure = error.localizedDescription
                Log.assistant.error("Assistant key could not be read: \(Log.code(error), privacy: .public)")
            }
            await self?.finishRefresh(generation: generation, saved: saved, failure: failure)
        }
    }

    private func finishRefresh(generation: Int, saved: Bool, failure: String?) {
        guard refreshGeneration == generation else { return }
        isSaved = saved
        readError = failure.map { "The Keychain could not be read: \($0)" }
        isChecking = false
    }

    /// Store `key` (trimmed). An empty key removes it.
    func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try currentStore.save(trimmed)
        if backgroundReads {
            refreshGeneration += 1
            isChecking = false
            isSaved = !trimmed.isEmpty
            readError = nil
        } else {
            refresh()
        }
    }

    func remove() throws { try save("") }

    /// The saved OpenRouter key, read only for the explicit "Use in Luuna" action in Settings → AI, which hands it to
    /// `lu auth set` and keeps nothing. Read off the main actor, so a stalled Keychain never freezes the window.
    func savedOpenRouterKey() async throws -> String? {
        let store = openRouterStore
        let key = try await Task.detached(priority: .userInitiated) { try store.read() }.value
        return key?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
