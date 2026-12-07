import AgentSessionsCore
import AppKit
import Foundation

/// Notices when an agent session starts needing you (a permission prompt or a question) and asks the
/// panel to open on Attention. Covers every agent that reports state: Claude Code through its own
/// session registry today, and agents with hooks or adapters as they are installed.
///
/// Runs from launch without polling: it wakes on `agentctl`'s change notification and on FSEvents in
/// Claude's registry. The first check is a baseline, so attention that already exists at launch never
/// opens the panel. New attention must last `confirmDelay` (an instantly answered prompt never pops
/// the panel) and must not be in the window or app already in front.
@MainActor
final class QuickPanelSessionAttention: ObservableObject {
    typealias Loader = @Sendable (AgentPaths, Bool) -> [MergedSession]

    /// Sessions waiting on you right now.
    @Published private(set) var sessions: [MergedSession] = []
    var onNewAttention: (([MergedSession]) -> Void)?
    /// Called whenever `sessions` changes, so a visible Attention view updates.
    var onChange: (() -> Void)?

    let paths: AgentPaths
    let confirmDelay: TimeInterval
    /// A session that looked like it was in front gets a second chance after this long: you may be
    /// in its app but looking at another session.
    let reminderDelay: TimeInterval
    private let load: Loader
    private let frontmost: @MainActor () -> String?
    private let watcher = QuickPanelAgentSessionsWatcher()
    private var seen: Set<String> = []
    /// New episodes waiting for their confirmation; accumulated so a second arrival never drops the first.
    private var awaiting: Set<String> = []
    private var hasBaseline = false
    private var generation = 0
    private var pending: DispatchWorkItem?
    private var reminders: [DispatchWorkItem] = []

    /// - Parameter load: the second argument asks for Kitty windows (needed only to tell focus).
    init(
        paths: AgentPaths = AgentPaths(), confirmDelay: TimeInterval = 2, reminderDelay: TimeInterval = 30,
        load: @escaping Loader = { paths, withTerminals in
            AgentSessionsSnapshot.load(
                paths: paths, terminals: withTerminals ? KittyInventory.windows() : nil, includeUsage: false
            ).sessions
        },
        frontmost: @escaping @MainActor () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    ) {
        self.paths = paths
        self.confirmDelay = confirmDelay
        self.reminderDelay = reminderDelay
        self.load = load
        self.frontmost = frontmost
    }

    /// Installs deterministic state without reading stores, arming watchers or notifying the panel.
    func replaceSnapshot(_ sessions: [MergedSession]) {
        stop()
        generation += 1
        self.sessions = sessions.filter { $0.state == .attention }
        seen = Set(self.sessions.map(Self.key))
        awaiting = []
        hasBaseline = true
    }

    func start() {
        watcher.start(registry: paths.claudeRegistry) { [weak self] in Task { await self?.check() } }
        Task { await check() }
    }

    func stop() {
        watcher.stop()
        pending?.cancel()
        pending = nil
        for reminder in reminders { reminder.cancel() }
        reminders = []
    }

    /// A new attention episode is a session plus its reason; once it clears, the next one is new again.
    static func key(_ session: MergedSession) -> String { "\(session.id)|\(session.reason ?? "")" }

    func check() async {
        generation += 1
        let current = generation
        let active = await read(withTerminals: false)
        guard current == generation else { return }
        if sessions != active {
            sessions = active
            onChange?()
        }
        let keys = Set(active.map(Self.key))
        let fresh = Set(keys.subtracting(seen))
        seen = keys
        Log.agents.debug(
            "attention check: \(keys.count, privacy: .public) waiting, \(fresh.count, privacy: .public) new, baseline \(self.hasBaseline, privacy: .public)"
        )
        guard hasBaseline else {
            hasBaseline = true
            return
        }
        awaiting = awaiting.union(fresh).intersection(keys)
        guard !fresh.isEmpty else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let batch = self.awaiting
                self.awaiting = []
                Task { await self.confirm(batch) }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + confirmDelay, execute: work)
    }

    /// Re-reads after the delay, with Kitty windows so focus is known, and notifies for what remains.
    /// Sessions that look like they're in front are checked again after `reminderDelay`.
    func confirm(_ fresh: Set<String>) async {
        let active = await read(withTerminals: true)
        let front = frontmost()
        let waiting = active.filter { fresh.contains(Self.key($0)) }
        let inFront = waiting.filter { Self.isInFront($0, frontmost: front) }
        let now = waiting.filter { !Self.isInFront($0, frontmost: front) }
        Log.agents.info(
            "attention confirm: \(fresh.count, privacy: .public) new, \(waiting.count, privacy: .public) still waiting, \(inFront.count, privacy: .public) in front, notifying \(now.count, privacy: .public)"
        )
        if !now.isEmpty { onNewAttention?(now) }
        guard !inFront.isEmpty else { return }
        let keys = Set(inFront.map(Self.key))
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.remind(keys) }
            }
        }
        reminders.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + reminderDelay, execute: work)
    }

    /// Still waiting long after it appeared in front of you: it was probably another session in the same app.
    func remind(_ keys: Set<String>) async {
        reminders.removeAll { $0.isCancelled }
        let still = await read(withTerminals: false).filter { keys.contains(Self.key($0)) }
        guard !still.isEmpty else { return }
        onNewAttention?(still)
    }

    private func read(withTerminals: Bool) async -> [MergedSession] {
        let paths = paths
        let load = load
        let all = await Task.detached(priority: .utility) { load(paths, withTerminals) }.value
        return all.filter { $0.state == .attention }
    }

    /// True when you're already looking at the session: its desktop app is in front, or Kitty is in
    /// front with the session's window focused. Unknown terminals count as not in front.
    static func isInFront(_ session: MergedSession, frontmost: String?) -> Bool {
        switch session.surface {
        case .claudeDesktop: return frontmost == "com.anthropic.claudefordesktop"
        case .codexDesktop: return frontmost == "com.openai.codex"
        case .rex: return frontmost == QuickPanelRex.bundleID
        default: return frontmost == "net.kovidgoyal.kitty" && session.location.kittyFocused
        }
    }
}
