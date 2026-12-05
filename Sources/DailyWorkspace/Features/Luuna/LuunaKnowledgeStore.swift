import DailyCore
import Foundation

/// Read-only Atlas memory, Beacon prompts and intent for one Luuna project, through fixed-argv `lu … --json`.
protocol LuunaKnowledgeReading: Sendable {
    func memory(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaMemoryRecord]
    func prompts(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaPromptRecord]
    func intent(_ projectID: String, _ connection: LuunaConnection) async throws -> LuunaIntentView
    func intentProposals(_ projectID: String, _ connection: LuunaConnection) async throws -> [LuunaIntentProposal]
}

extension LuunaCLIReader: LuunaKnowledgeReading {}

/// The selected Luuna project's Expertise (Atlas memory), Prompts (Beacon) and Roots (intent and its pending
/// proposals), read-only. Like `LuunaWorkStore`, a connection or project change starts a new session and every
/// response from an older one is discarded; each observation keeps its last good value and time across failures.
/// Nothing here writes to Luuna: proposals are listed, never accepted or rejected.
@MainActor
final class LuunaKnowledgeStore: ObservableObject {
    @Published private(set) var memory = LuunaObservation<[LuunaMemoryRecord]>()
    @Published private(set) var prompts = LuunaObservation<[LuunaPromptRecord]>()
    @Published private(set) var intent = LuunaObservation<LuunaIntentView>()
    @Published private(set) var proposals = LuunaObservation<[LuunaIntentProposal]>()
    @Published private(set) var isRefreshing = false

    private let reader: any LuunaKnowledgeReading
    private let now: () -> Date
    private var connection: LuunaConnection?
    private(set) var projectID: String?
    private var generation = 0
    private var refreshingGeneration: Int?

    init(reader: any LuunaKnowledgeReading, now: @escaping () -> Date = Date.init) {
        self.reader = reader
        self.now = now
    }

    /// The project these observations belong to, with its origin.
    var observedProjectBinding: LuunaProjectBinding? {
        guard let connection, let projectID else { return nil }
        return LuunaProjectBinding(origin: connection.origin, projectID: projectID)
    }

    /// Use another connection or project. Any change clears every observation.
    func connect(origin: LuunaOrigin, token: String?, projectID: String?) {
        let token = token.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let next = token.map { LuunaConnection(origin: origin, token: $0) }
        guard next != connection || projectID != self.projectID else { return }
        connection = next
        self.projectID = projectID
        generation += 1
        refreshingGeneration = nil
        isRefreshing = false
        memory = LuunaObservation()
        prompts = LuunaObservation()
        intent = LuunaObservation()
        proposals = LuunaObservation()
    }

    /// Reads all four projections at once. Without a token every one is unauthorized; without a project they stay
    /// "not read".
    func refresh() async {
        let generation = generation
        guard refreshingGeneration != generation else { return }
        guard let connection, let projectID else {
            let state: LuunaReadState = connection == nil ? .unauthorized : .unavailable(.notChecked)
            let date = now()
            memory.recordFailure(state, at: date)
            prompts.recordFailure(state, at: date)
            intent.recordFailure(state, at: date)
            proposals.recordFailure(state, at: date)
            return
        }
        refreshingGeneration = generation
        isRefreshing = true
        defer {
            if generation == self.generation {
                refreshingGeneration = nil
                isRefreshing = false
            }
        }
        async let memoryRead = read { try await $0.memory(projectID, connection) }
        async let promptRead = read { try await $0.prompts(projectID, connection) }
        async let intentRead = read { try await $0.intent(projectID, connection) }
        async let proposalRead = read { try await $0.intentProposals(projectID, connection) }
        let (newMemory, newPrompts, newIntent, newProposals) = await (
            memoryRead, promptRead, intentRead, proposalRead
        )
        guard generation == self.generation, !Task.isCancelled else {
            Log.luuna.info("Discarded Luuna knowledge reads from an earlier connection or project")
            return
        }
        if let newMemory {
            // `--include-user` is never passed, so a user-scoped record means the answer is not the one asked for.
            record(
                newMemory.flatMap { records in
                    records.contains { $0.scope.rawValue == "user" } ? .failure(.undecodable) : .success(records)
                }, in: \.memory, state: { $0.isEmpty ? .empty : .populated })
        }
        if let newPrompts { record(newPrompts, in: \.prompts, state: { $0.isEmpty ? .empty : .populated }) }
        if let newIntent {
            record(newIntent, in: \.intent, state: { $0.nodes.isEmpty && $0.edges.isEmpty ? .empty : .populated })
        }
        if let newProposals { record(newProposals, in: \.proposals, state: { $0.isEmpty ? .empty : .populated }) }
    }

    private func read<Value: Sendable>(_ operation: (any LuunaKnowledgeReading) async throws -> Value) async
        -> Result<Value, LuunaReadFailure>?
    {
        do {
            let value = try await operation(reader)
            return Task.isCancelled ? nil : .success(value)
        } catch is CancellationError {
            return nil
        } catch let failure as LuunaReadFailure {
            return Task.isCancelled ? nil : .failure(failure)
        } catch {
            return Task.isCancelled ? nil : .failure(.unavailable(.cannotConnect))
        }
    }

    private func record<Value>(
        _ result: Result<Value, LuunaReadFailure>,
        in keyPath: ReferenceWritableKeyPath<LuunaKnowledgeStore, LuunaObservation<Value>>,
        state: (Value) -> LuunaReadState = { _ in .populated }
    ) {
        switch result {
        case .success(let value): self[keyPath: keyPath].recordSuccess(value, state: state(value), at: now())
        case .failure(let failure):
            Log.luuna.notice("Luuna knowledge read failed")
            self[keyPath: keyPath].recordFailure(failure.state, at: now())
        }
    }
}
