import AgentSessionsCore
import Foundation
import notify

/// Usage figures for the Usage view, read on demand.
struct QuickPanelUsageSnapshot: Equatable, Sendable {
    var today: UsageSummary
    var week: UsageSummary
    var month: UsageSummary
    var rateLimits: [RateLimitSnapshot]
    var takenMs: Int64
}

/// Everything one session's board shows.
struct QuickPanelSessionBoardData: Equatable, Sendable {
    var session: MergedSession
    var stored: StoredSession?
    var statistics: SessionStatistics
    var rateLimits: [RateLimitSnapshot]
    var transcriptBytes: Int64?
    var takenMs: Int64
}

/// Fires when agent session data may have changed: `agentctl` posts a Darwin notification after every
/// commit, and Claude Code rewrites its registry files in place (seen through FSEvents file events).
/// Bursts are coalesced; nothing polls.
@MainActor
final class QuickPanelAgentSessionsWatcher {
    private var notifyToken: Int32 = -1
    private var registryEvents: QuickPanelFileEvents?
    private var pending: DispatchWorkItem?
    private let delay: TimeInterval

    init(delay: TimeInterval = 0.2) { self.delay = delay }

    var isWatching: Bool { notifyToken >= 0 || registryEvents?.isRunning == true }

    func start(registry: URL, onChange: @escaping @MainActor () -> Void) {
        stop()
        var token: Int32 = -1
        let status = notify_register_dispatch(AgentSessionsSignal.name, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(onChange) }
        }
        if status == UInt32(NOTIFY_STATUS_OK) { notifyToken = token }
        let events = QuickPanelFileEvents(path: registry.path) { [weak self] in self?.schedule(onChange) }
        events.start()
        registryEvents = events
    }

    func stop() {
        if notifyToken >= 0 {
            notify_cancel(notifyToken)
            notifyToken = -1
        }
        registryEvents?.stop()
        registryEvents = nil
        pending?.cancel()
        pending = nil
    }

    private func schedule(_ onChange: @escaping @MainActor () -> Void) {
        pending?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { onChange() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Agent sessions across Kitty, Rex and the desktop apps, read in-process from `agentctl`'s store
/// (read-only) and Claude's live registry. The app never runs `agentctl` or writes the store.
@MainActor
final class QuickPanelAgentSessions: ObservableObject {
    typealias Loader = @Sendable (AgentPaths) -> AgentSessionsSnapshot
    typealias UsageLoader = @Sendable (AgentPaths) -> Result<QuickPanelUsageSnapshot, AgentStoreReadError>
    typealias BoardLoader =
        @Sendable (AgentPaths, MergedSession) -> Result<
            QuickPanelSessionBoardData, AgentStoreReadError
        >

    @Published private(set) var snapshot: AgentSessionsSnapshot?
    @Published private(set) var usage: Result<QuickPanelUsageSnapshot, AgentStoreReadError>?
    @Published private(set) var board: Result<QuickPanelSessionBoardData, AgentStoreReadError>?
    /// The session the board shows, by `MergedSession.id`.
    private(set) var boardSessionID: String?
    let paths: AgentPaths
    private let load: Loader
    private let loadUsage: UsageLoader
    private let loadBoard: BoardLoader
    private var generation = 0
    private var usageGeneration = 0
    private var boardGeneration = 0
    private let watcher = QuickPanelAgentSessionsWatcher()

    init(
        paths: AgentPaths = AgentPaths(),
        load: @escaping Loader = { paths in
            AgentSessionsSnapshot.load(paths: paths, terminals: KittyInventory.windows())
        },
        loadUsage: @escaping UsageLoader = { QuickPanelAgentSessions.readUsage($0) },
        loadBoard: @escaping BoardLoader = { QuickPanelAgentSessions.readBoard($0, session: $1) }
    ) {
        self.paths = paths
        self.load = load
        self.loadUsage = loadUsage
        self.loadBoard = loadBoard
    }

    /// Reads off the main actor; a response older than the latest request is discarded.
    func refresh() async {
        generation += 1
        let current = generation
        let paths = paths
        let load = load
        let result = await Task.detached(priority: .userInitiated) { load(paths) }.value
        guard current == generation else { return }
        replaceSnapshot(result)
    }

    /// Installs a snapshot directly (tests, and every refresh).
    func replaceSnapshot(_ value: AgentSessionsSnapshot) { snapshot = value }

    func refreshUsage() async {
        usageGeneration += 1
        let current = usageGeneration
        let paths = paths
        let loadUsage = loadUsage
        let result = await Task.detached(priority: .userInitiated) { loadUsage(paths) }.value
        guard current == usageGeneration else { return }
        usage = result
    }

    /// Opens (or reloads) the board for one session. Closing it is `closeBoard()`.
    func openBoard(_ session: MergedSession) async {
        boardSessionID = session.id
        if case .success(let data)? = board, data.session.id != session.id { board = nil }
        boardGeneration += 1
        let current = boardGeneration
        let paths = paths
        let loadBoard = loadBoard
        let result = await Task.detached(priority: .userInitiated) { loadBoard(paths, session) }.value
        guard current == boardGeneration, boardSessionID == session.id else { return }
        board = result
    }

    func closeBoard() {
        boardSessionID = nil
        boardGeneration += 1
        board = nil
    }

    /// Installs a board directly (tests and snapshots), as `replaceSnapshot` does for the session list.
    func replaceBoard(_ value: Result<QuickPanelSessionBoardData, AgentStoreReadError>?, sessionID: String?) {
        boardGeneration += 1
        boardSessionID = sessionID
        board = value
    }

    /// The live merged session for an id, from the latest snapshot.
    func session(id: String) -> MergedSession? { snapshot?.sessions.first { $0.id == id } }

    nonisolated static func readUsage(_ paths: AgentPaths) -> Result<QuickPanelUsageSnapshot, AgentStoreReadError> {
        do {
            let reader = try AgentStoreReader(paths: paths)
            let now = Clock.nowMilliseconds()
            let monthStart = UsageSummary.startOfDay(daysBack: 29)
            let records = try reader.usage(fromMs: monthStart, toMs: now + 1)
            let today = UsageSummary.startOfDay(daysBack: 0)
            let week = UsageSummary.startOfDay(daysBack: 6)
            return .success(
                QuickPanelUsageSnapshot(
                    today: UsageSummary.build(records.filter { $0.timestampMs >= today }, fromMs: today, toMs: now),
                    week: UsageSummary.build(records.filter { $0.timestampMs >= week }, fromMs: week, toMs: now),
                    month: UsageSummary.build(records, fromMs: monthStart, toMs: now),
                    rateLimits: try reader.rateLimits(), takenMs: now))
        } catch let error as AgentStoreReadError {
            return .failure(error)
        } catch {
            return .failure(.failed(String(describing: error)))
        }
    }

    nonisolated static func readBoard(
        _ paths: AgentPaths, session: MergedSession
    ) -> Result<QuickPanelSessionBoardData, AgentStoreReadError> {
        do {
            let reader = try AgentStoreReader(paths: paths)
            let stored = try reader.session(agent: session.agent, sessionID: session.sessionID)
            let records = try reader.usage(fromMs: 0, agent: session.agent, sessionID: session.sessionID)
            let statistics = SessionStatistics.build(
                records, contextWindow: stored?.contextWindow, model: session.model ?? stored?.model)
            let transcript = stored?.transcriptPath.flatMap { FileIdentity.of(path: $0)?.size }
            return .success(
                QuickPanelSessionBoardData(
                    session: session, stored: stored, statistics: statistics,
                    rateLimits: try reader.rateLimits().filter { $0.agent == session.agent },
                    transcriptBytes: transcript, takenMs: Clock.nowMilliseconds()))
        } catch let error as AgentStoreReadError {
            return .failure(error)
        } catch {
            return .failure(.failed(String(describing: error)))
        }
    }

    /// Refreshes on `agentctl` commits and Claude registry changes while the panel is visible.
    func startWatching(onChange: @escaping @MainActor () -> Void) {
        watcher.start(registry: paths.claudeRegistry) { [weak self] in
            guard let self else { return }
            Task {
                await self.refresh()
                if self.usage != nil { await self.refreshUsage() }
                if let id = self.boardSessionID, let session = self.session(id: id) { await self.openBoard(session) }
                onChange()
            }
        }
    }

    func stopWatching() { watcher.stop() }
}
