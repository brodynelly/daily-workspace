import Combine
import CoreServices
import DailyCore
import EventKit
import Foundation

/// Event triggers for the Sentinel (docs/SENTINEL.md, piece 2). Watches the vault, the Luuna work store and the
/// calendar while the app is open and calls `onTrigger` with the reason a sweep is worth running:
///
/// - `.vaultChanged` when an in-scope `.md` note under the vault root changes (FSEvents, `VaultScope.standard`,
///   nested repositories left out),
/// - `.luunaChanged` when a board or ticket list the app already read changes to a different value (a first read,
///   a failed read or a project switch is not a change),
/// - `.calendarChanged` on `EKEventStoreChanged`.
///
/// Each reason is debounced by `debounce` (2 minutes): the first event schedules one fire, and every event of the
/// same reason until it fires is folded into it, so a burst of saves gives one trigger and steady editing gives at
/// most one per 2 minutes. The triggers read no note text, ticket or event content beyond comparing values the
/// stores already hold, and never write. `AppModel` connects `onTrigger` to `SentinelScheduler.requestSweep(reason:)`.
@MainActor
final class SentinelTriggers {
    static let debounce: TimeInterval = 120

    /// Called on the main actor once per debounced burst.
    var onTrigger: ((SentinelSweepReason) -> Void)?

    private(set) var isRunning = false

    private let vaultRoot: () -> URL?
    private let luunaChanges: AnyPublisher<SentinelLuunaState, Never>?
    private let notificationCenter: NotificationCenter
    private let clock: any SentinelTriggerClock
    private let interval: TimeInterval
    private let scope: VaultScope

    private var watchedRoot: URL?
    private var vaultEvents: SentinelVaultEvents?
    private var luunaSubscription: AnyCancellable?
    private var lastLuuna: SentinelLuunaState?
    private var calendarObserver: (any NSObjectProtocol)?
    private var pending: [SentinelSweepReason: any SentinelTriggerTimer] = [:]

    /// - Parameters:
    ///   - vaultRoot: the vault folder, read at each `start()`. The caller keeps its security scope open.
    ///   - luunaChanges: board and ticket values, usually `SentinelTriggers.luunaChanges(of:)`; nil watches no Luuna.
    ///   - notificationCenter: where `EKEventStoreChanged` is observed, from any event store.
    init(
        vaultRoot: @escaping () -> URL?,
        luunaChanges: AnyPublisher<SentinelLuunaState, Never>?,
        notificationCenter: NotificationCenter = .default,
        clock: any SentinelTriggerClock = SentinelTaskClock(),
        debounce: TimeInterval = SentinelTriggers.debounce,
        scope: VaultScope = .standard
    ) {
        self.vaultRoot = vaultRoot
        self.luunaChanges = luunaChanges
        self.notificationCenter = notificationCenter
        self.clock = clock
        interval = debounce
        self.scope = scope
    }

    /// Starts watching. Calling it while running does nothing; after `stop()` it reads the vault root again.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        startVault()
        startLuuna()
        startCalendar()
    }

    /// Stops every watcher and drops pending fires. Nothing is delivered after it returns.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        vaultEvents?.stop()
        vaultEvents = nil
        watchedRoot = nil
        luunaSubscription?.cancel()
        luunaSubscription = nil
        lastLuuna = nil
        if let calendarObserver { notificationCenter.removeObserver(calendarObserver) }
        calendarObserver = nil
        for timer in pending.values { timer.cancel() }
        pending = [:]
    }

    // MARK: Sources

    private func startVault() {
        guard let root = vaultRoot()?.standardizedFileURL else { return }
        watchedRoot = root
        let events = SentinelVaultEvents(path: Self.canonicalPath(root)) { [weak self] batch in
            self?.vaultEventsArrived(paths: batch.paths, movedFolders: batch.movedFolders, mustRescan: batch.mustRescan)
        }
        events.start()
        vaultEvents = events
    }

    private func startLuuna() {
        guard let luunaChanges else { return }
        luunaSubscription = luunaChanges.sink { [weak self] state in
            self?.luunaStateArrived(state)
        }
    }

    private func startCalendar() {
        calendarObserver = notificationCenter.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.calendarChanged() }
            } else {
                Task { @MainActor in self?.calendarChanged() }
            }
        }
    }

    // MARK: Events (internal for tests)

    /// `movedFolders` are folders FSEvents reports as created, removed or renamed: a folder move can bring notes
    /// into scope or take them out without an event for each note, so an in-scope folder counts as a change.
    func vaultEventsArrived(paths: [String], movedFolders: [String] = [], mustRescan: Bool) {
        guard isRunning, let root = watchedRoot else { return }
        if mustRescan || paths.contains(where: { Self.isInScopeNote($0, root: root, scope: scope) })
            || movedFolders.contains(where: { Self.isInScopeFolder($0, root: root, scope: scope) })
        {
            schedule(.vaultChanged)
        }
    }

    func luunaStateArrived(_ state: SentinelLuunaState) {
        guard isRunning else { return }
        defer { lastLuuna = state }
        guard let previous = lastLuuna, state.differs(from: previous) else { return }
        schedule(.luunaChanged)
    }

    func calendarChanged() {
        guard isRunning else { return }
        schedule(.calendarChanged)
    }

    private func schedule(_ reason: SentinelSweepReason) {
        guard pending[reason] == nil else { return }
        pending[reason] = clock.schedule(after: interval) { [weak self] in
            guard let self else { return }
            pending[reason] = nil
            guard isRunning else { return }
            onTrigger?(reason)
        }
    }

    // MARK: Scope

    /// Whether an FSEvents path is an in-scope Markdown note of the vault at `root`: under the root, ending in
    /// `.md`, not excluded by `scope` and not inside a nested repository.
    nonisolated static func isInScopeNote(_ path: String, root: URL, scope: VaultScope = .standard) -> Bool {
        guard path.lowercased().hasSuffix(".md") else { return false }
        return isInScope(path, isDirectory: false, root: root, scope: scope)
    }

    /// Whether an FSEvents folder path is an in-scope folder of the vault at `root` (not the root itself).
    nonisolated static func isInScopeFolder(_ path: String, root: URL, scope: VaultScope = .standard) -> Bool {
        isInScope(path, isDirectory: true, root: root, scope: scope)
    }

    private nonisolated static func isInScope(_ path: String, isDirectory: Bool, root: URL, scope: VaultScope) -> Bool {
        let filePath = URL(fileURLWithPath: path).standardizedFileURL.path
        let rootPaths = Set([root.standardizedFileURL.path, canonicalPath(root)])
        guard let rootPath = rootPaths.first(where: { filePath.hasPrefix($0 == "/" ? $0 : $0 + "/") }) else {
            return false
        }
        let relative = String(filePath.dropFirst(rootPath == "/" ? 1 : rootPath.count + 1))
        guard !relative.isEmpty, scope.exclusion(forPath: relative, isDirectory: isDirectory) == nil else {
            return false
        }
        return !isInsideNestedRepository(relative, rootPath: rootPath, includingLast: isDirectory)
    }

    /// The real path of `url` (symlinks resolved, `/var` → `/private/var`), or its standardized path when it does
    /// not exist. FSEvents reports real paths.
    nonisolated static func canonicalPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private nonisolated static func isInsideNestedRepository(
        _ relative: String, rootPath: String, includingLast: Bool
    ) -> Bool {
        let components = relative.split(separator: "/")
        let folders = includingLast ? components[...] : components.dropLast()
        var current = URL(fileURLWithPath: rootPath, isDirectory: true)
        for folder in folders {
            current.appendPathComponent(String(folder), isDirectory: true)
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) { return true }
        }
        return false
    }
}

/// The Luuna values the triggers compare: the observed project's board and ticket list, nil before a first read.
struct SentinelLuunaState: Equatable, Sendable {
    var board: LuunaBoard?
    var tickets: [LuunaTicketRecord]?

    /// A change is a value that was read before and now reads differently. A first read (nil → value) or a reset
    /// (value → nil, on a project or connection switch) is not a change.
    func differs(from previous: SentinelLuunaState) -> Bool {
        func changed<T: Equatable>(_ old: T?, _ new: T?) -> Bool {
            guard let old, let new else { return false }
            return old != new
        }
        return changed(previous.board, board) || changed(previous.tickets, tickets)
    }
}

extension SentinelTriggers {
    /// Board and ticket values of `store`, as it publishes them. Failed reads keep the last good value, so they
    /// do not count as changes.
    static func luunaChanges(of store: LuunaWorkStore) -> AnyPublisher<SentinelLuunaState, Never> {
        store.$board.combineLatest(store.$tickets)
            .map { SentinelLuunaState(board: $0.value, tickets: $1.value) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

// MARK: Clock

/// A scheduled debounced fire.
@MainActor
protocol SentinelTriggerTimer: AnyObject {
    func cancel()
}

/// Schedules debounced fires. The app uses `SentinelTaskClock`; tests drive a fake.
@MainActor
protocol SentinelTriggerClock: AnyObject {
    func schedule(
        after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> any SentinelTriggerTimer
}

@MainActor
final class SentinelTaskClock: SentinelTriggerClock {
    nonisolated init() {}

    func schedule(
        after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> any SentinelTriggerTimer {
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return SentinelTaskTimer(task: task)
    }
}

@MainActor
private final class SentinelTaskTimer: SentinelTriggerTimer {
    private let task: Task<Void, Never>

    init(task: Task<Void, Never>) { self.task = task }

    func cancel() { task.cancel() }
}

// MARK: Vault events

/// FSEvents on the vault folder with per-file events and their paths, delivered on the main queue. Like
/// `QuickPanelFileEvents`, but the handler gets the changed paths, the folders created, removed or renamed, and
/// whether FSEvents dropped events (`mustRescan`), so the triggers can apply the vault scope. Never reads file
/// content.
@MainActor
final class SentinelVaultEvents {
    /// Read in the nonisolated deinit, which runs after every other use has ended.
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private let path: String
    private let latency: CFTimeInterval
    struct Batch: Sendable {
        var paths: [String]
        var movedFolders: [String]
        var mustRescan: Bool
    }

    private let handler: @MainActor (Batch) -> Void

    init(path: String, latency: CFTimeInterval = 1, handler: @escaping @MainActor (Batch) -> Void) {
        self.path = path
        self.latency = latency
        self.handler = handler
    }

    var isRunning: Bool { stream != nil }

    func start() {
        guard stream == nil, FileManager.default.fileExists(atPath: path) else { return }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let events = Unmanaged<SentinelVaultEvents>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
            let paths = array.compactMap { $0 as? String }
            let rescanFlags = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
            let flags = Array(UnsafeBufferPointer(start: eventFlags, count: count))
            let moveFlags = FSEventStreamEventFlags(
                kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
                    | kFSEventStreamEventFlagItemRenamed)
            let isDirectory = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)
            let movedFolders = zip(paths, flags).filter { $1 & isDirectory != 0 && $1 & moveFlags != 0 }.map { $0.0 }
            let batch = Batch(
                paths: paths, movedFolders: movedFolders, mustRescan: flags.contains { $0 & rescanFlags != 0 })
            MainActor.assumeIsolated { events.handler(batch) }
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard
            let created = FSEventStreamCreate(
                nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency, flags)
        else { return }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
