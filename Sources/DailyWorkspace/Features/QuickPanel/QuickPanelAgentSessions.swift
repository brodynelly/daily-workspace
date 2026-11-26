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

/// Agent sessions across Kitty, Rex and the desktop apps, read in-process from `agentctl`'s store
/// (read-only) and Claude's live registry. The app never runs `agentctl` or writes the store.
///
/// While the panel is visible it refreshes when `agentctl` posts its change notification or Claude's
/// registry folder changes; it never polls.
@MainActor
final class QuickPanelAgentSessions: ObservableObject {
    typealias Loader = @Sendable (AgentPaths) -> AgentSessionsSnapshot
    typealias UsageLoader = @Sendable (AgentPaths) -> Result<QuickPanelUsageSnapshot, AgentStoreReadError>

    @Published private(set) var snapshot: AgentSessionsSnapshot?
    @Published private(set) var usage: Result<QuickPanelUsageSnapshot, AgentStoreReadError>?
    let paths: AgentPaths
    private let load: Loader
    private let loadUsage: UsageLoader
    private var generation = 0
    private var usageGeneration = 0
    private var notifyToken: Int32 = -1
    private var registryWatcher: DispatchSourceFileSystemObject?
    private var pendingRefresh: DispatchWorkItem?
    private var onChange: (@MainActor () -> Void)?

    init(
        paths: AgentPaths = AgentPaths(),
        load: @escaping Loader = { paths in
            AgentSessionsSnapshot.load(paths: paths, terminals: KittyInventory.windows())
        },
        loadUsage: @escaping UsageLoader = { QuickPanelAgentSessions.readUsage($0) }
    ) {
        self.paths = paths
        self.load = load
        self.loadUsage = loadUsage
    }

    /// Reads off the main actor; a response older than the latest request is discarded.
    func refresh() async {
        generation += 1
        let current = generation
        let paths = paths
        let load = load
        let result = await Task.detached(priority: .userInitiated) { load(paths) }.value
        guard current == generation else { return }
        snapshot = result
    }

    func refreshUsage() async {
        usageGeneration += 1
        let current = usageGeneration
        let paths = paths
        let loadUsage = loadUsage
        let result = await Task.detached(priority: .userInitiated) { loadUsage(paths) }.value
        guard current == usageGeneration else { return }
        usage = result
    }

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

    /// Starts listening for `agentctl` commits and Claude registry changes. Idempotent.
    func startWatching(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        if notifyToken < 0 {
            var token: Int32 = -1
            let status = notify_register_dispatch(AgentSessionsSignal.name, &token, .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
            if status == UInt32(NOTIFY_STATUS_OK) { notifyToken = token }
        }
        if registryWatcher == nil {
            let descriptor = open(paths.claudeRegistry.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .attrib], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scheduleRefresh() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            registryWatcher = source
        }
    }

    func stopWatching() {
        if notifyToken >= 0 {
            notify_cancel(notifyToken)
            notifyToken = -1
        }
        registryWatcher?.cancel()
        registryWatcher = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        onChange = nil
    }

    /// Coalesces bursts (a hook commit plus its catch-up scan) into one read.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    await self.refresh()
                    if self.usage != nil { await self.refreshUsage() }
                    self.onChange?()
                }
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}
