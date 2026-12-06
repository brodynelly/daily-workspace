import DailyCore
import Foundation

/// The Sentinel (docs/SENTINEL.md): the manager's background hole-hunt while the app is open. Deterministic detectors
/// sweep every `sweepMinutes` and when a trigger asks; new candidates go to a read-only model pass; findings reach
/// Brody only at question-digest moments outside quiet hours (ADR 0107: the manager never interrupts). Feedback on a
/// finding tunes its detector. It never writes anything but its own `sentinel.json`.
@MainActor
final class SentinelScheduler: ObservableObject {
    /// What the Sentinel is doing, for the activity line on Today and in Settings.
    enum Activity: Equatable {
        case off
        case idle
        case sweeping
        case judging
        case hunting
        /// Detectors ran but the model step could not (no key, token cap, a failed request). Findings still show.
        case limited(String)
    }

    @Published private(set) var ledger = SentinelLedger()
    @Published private(set) var activity = Activity.off
    @Published private(set) var storageError: String?
    /// Areas the last sweep could not read, with the adapter's reason, so an unreadable source is never shown as
    /// "nothing needs you" (AGENTS.md).
    @Published private(set) var unreadAreas: [SentinelArea: String] = [:]

    /// Debounce for triggers: at most one sweep this often.
    static let minimumGap: TimeInterval = 120
    /// Most candidates judged in one model request.
    static let triageBatch = 20
    /// Tokens one model round may use. A step starts only with at least this much of the daily cap left, and its
    /// rounds are sized to what is left.
    static let roundReserve = 12_000

    private let store: SentinelLedgerStore
    private let isEnabled: () -> Bool
    private let settings: () -> SentinelSettings
    private let now: () -> Date
    private let calendar: Calendar
    /// Builds what detectors look at; set by `AppModel`.
    var makeSnapshot: (() async -> SentinelSnapshot)?
    /// A read-only Assistant session for one model step that fits in the given tokens, or nil when the Assistant
    /// cannot run; set by `AppModel`.
    var makeSession: ((Int) -> AssistantSession?)?
    /// The selected vault's identity, so note findings never carry across vaults; set by `AppModel`.
    var vaultKey: (() -> String?)?
    /// Hands a digest to the person (a notification); set by `AppModel`.
    var deliver: (([SentinelFinding]) -> Void)?
    /// Detectors to run; tests replace them.
    var detectors: [any SentinelDetector] = SentinelDetectors.all

    nonisolated(unsafe) private var timer: Timer?
    private var running = false
    private var pendingReason: SentinelSweepReason?
    private var lastSweepStart: Date?
    private var session: AssistantSession?
    /// Bumped by `cancelRunning`, so an answer from a cancelled step (a vault switch) is never applied.
    private var generation = 0

    init(
        store: SentinelLedgerStore, isEnabled: @escaping () -> Bool, settings: @escaping () -> SentinelSettings,
        now: @escaping () -> Date = { Date() }, calendar: Calendar = .current
    ) {
        self.store = store
        self.isEnabled = isEnabled
        self.settings = settings
        self.now = now
        self.calendar = calendar
        load()
    }

    deinit {
        timer?.invalidate()
    }

    func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { await tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancelRunning()
    }

    /// Stop a model step at once (the Assistant or the Sentinel was turned off).
    func cancelRunning() {
        generation += 1
        session?.setEnabled(false)
        if !isEnabled() { activity = .off }
    }

    /// Ask for a sweep soon. Triggers call this; it runs at the next check at least `minimumGap` after the last one.
    func requestSweep(reason: SentinelSweepReason) {
        guard isEnabled() else { return }
        pendingReason = reason
    }

    /// One check: a due or requested sweep, else a due hunt, then a due digest.
    func tick() async {
        guard isEnabled() else {
            activity = .off
            return
        }
        if activity == .off { activity = .idle }
        guard !running else { return }
        let date = now()
        let config = settings()
        let gapPassed = lastSweepStart.map { date.timeIntervalSince($0) >= Self.minimumGap } ?? true
        let clockDue =
            ledger.lastSweepAt.map { date.timeIntervalSince($0) >= Double(config.sweepMinutes) * 60 } ?? true
        if gapPassed, clockDue || pendingReason != nil {
            await sweep(reason: pendingReason ?? .clock)
        } else if config.dueHunt(lastHunt: ledger.lastHuntAt, now: date, calendar: calendar) != nil {
            await hunt()
        }
        deliverIfDue()
    }

    /// Run detectors, fold their candidates in, and judge the new ones.
    func sweep(reason: SentinelSweepReason) async {
        guard !running, let makeSnapshot else { return }
        running = true
        defer { running = false }
        pendingReason = nil
        lastSweepStart = now()
        activity = .sweeping
        let started = generation
        let snapshot = await makeSnapshot()
        guard isEnabled(), started == generation else {
            // Turned off, or the vault switched while sources were read: the snapshot may mix two vaults.
            activity = isEnabled() ? .idle : .off
            return
        }
        let checked = Set(SentinelArea.allCases.filter { snapshot.isAvailable($0) })
        unreadAreas = Self.unread(snapshot)
        let candidates = SentinelDetectors.candidates(in: snapshot, tuning: ledger.tuning, detectors: detectors)
        var updated = ledger
        updated.useVault(vaultKey?())
        let fresh = updated.merge(candidates, checkedAreas: checked, now: now())
        persist(updated)
        Log.assistant.info(
            "Sentinel sweep (\(reason.rawValue, privacy: .public)): \(candidates.count) candidates, \(fresh.count) new")
        activity = .idle
        guard !fresh.isEmpty else { return }
        for start in stride(from: 0, to: fresh.count, by: Self.triageBatch) {
            let batch = Array(fresh[start..<min(start + Self.triageBatch, fresh.count)])
            guard await judge(batch) else { break }
        }
    }

    /// The daily deep hunt: the model looks for holes the detectors cannot see, citing what its tools returned.
    func hunt() async {
        guard !running else { return }
        running = true
        defer { running = false }
        var updated = ledger
        updated.useVault(vaultKey?())
        updated.lastHuntAt = now()
        persist(updated)
        let known = ledger.visible(at: now()).map(\.candidate.title)
        guard let turn = await ask(SentinelPrompts.hunt(known: known, at: timeText()), as: .hunting) else { return }
        let cited = Set(turn.citations.map(\.value))
        let found = SentinelPrompts.parseHunt(turn.finalAnswer, citedIDs: cited, model: turn.model)
        updated = ledger
        let added = updated.addHunt(found, now: now())
        persist(updated)
        Log.assistant.info("Sentinel hunt: \(added) new")
    }

    // MARK: The person

    func record(_ feedback: SentinelFeedback, for id: UUID) {
        var updated = ledger
        updated.record(feedback, for: id, now: now())
        persist(updated)
    }

    func snooze(_ id: UUID, until: Date) {
        var updated = ledger
        updated.snooze(id, until: until, now: now())
        persist(updated)
    }

    var visible: [SentinelFinding] { ledger.visible(at: now()) }

    var tokensUsedToday: Int { ledger.tokensUsed(on: now(), calendar: calendar) }

    // MARK: Internals

    /// Judge one batch; false when the model step is unavailable, so the rest are not tried.
    private func judge(_ batch: [SentinelCandidate]) async -> Bool {
        guard let turn = await ask(SentinelPrompts.triage(batch, at: timeText()), as: .judging) else { return false }
        let verdicts = SentinelPrompts.parseTriage(turn.finalAnswer, candidates: batch, model: turn.model)
        var updated = ledger
        updated.applyTriage(verdicts, now: now())
        persist(updated)
        return true
    }

    private struct Answer {
        let finalAnswer: String
        let citations: [ToolCitation]
        let model: String
    }

    /// Run one read-only model turn within the daily token cap. Nil when it could not run; `activity` says why.
    private func ask(_ question: String, as step: Activity) async -> Answer? {
        let remaining = settings().dailyTokenCap - ledger.tokensUsed(on: now(), calendar: calendar)
        guard remaining >= Self.roundReserve else {
            activity = .limited("Daily token cap reached. Findings are shown without review until tomorrow.")
            return nil
        }
        guard let session = makeSession?(remaining) else {
            activity = .limited("The Assistant is off or has no key. Findings are shown without review.")
            return nil
        }
        activity = step
        self.session = session
        let started = generation
        defer {
            self.session = nil
            // Each step is its own conversation: drop Luuna's copy and its tool results once the answer is read.
            session.luunaEngine?.discard(session.conversationID)
        }
        session.send(question)
        await session.waitForCompletion()
        var updated = ledger
        let usage = session.conversationUsage
        updated.addTokens(usage.totalInputTokens + usage.outputTokens, at: now(), calendar: calendar)
        persist(updated)
        guard started == generation else {
            activity = isEnabled() ? .idle : .off
            return nil
        }
        guard let turn = session.turns.last, session.error == nil else {
            activity = .limited("The last review failed. Findings are shown without review.")
            return nil
        }
        activity = isEnabled() ? .idle : .off
        return Answer(
            finalAnswer: turn.finalAnswer, citations: turn.citations,
            model: turn.fallbackModel ?? session.configuration.model)
    }

    private func deliverIfDue() {
        guard isEnabled() else { return }
        let date = now()
        guard let moment = settings().dueDigest(lastDigest: ledger.lastDigestAt, now: date, calendar: calendar)
        else { return }
        let items = ledger.undelivered(at: date)
        var updated = ledger
        updated.markDelivered(items.map(\.id), digestAt: moment)
        guard persist(updated) else { return }
        if !items.isEmpty { deliver?(items) }
    }

    private static func unread(_ snapshot: SentinelSnapshot) -> [SentinelArea: String] {
        var unread: [SentinelArea: String] = [:]
        for area in SentinelArea.allCases where !snapshot.isAvailable(area) {
            if case .unavailable(let reason) = snapshot.sources[area] {
                unread[area] = reason
            } else {
                unread[area] = "not read"
            }
        }
        return unread
    }

    private func timeText() -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: now())
    }

    private func load() {
        do {
            ledger = try store.load()
            storageError = nil
        } catch {
            Log.assistant.error("Sentinel findings could not be read: \(Log.code(error), privacy: .public)")
            storageError = "Sentinel findings could not be read; the file was set aside."
        }
    }

    @discardableResult
    private func persist(_ updated: SentinelLedger) -> Bool {
        do {
            try store.save(updated)
            ledger = updated
            storageError = nil
            return true
        } catch {
            Log.assistant.error("Sentinel findings could not be saved: \(Log.code(error), privacy: .public)")
            storageError = "Sentinel findings could not be saved."
            return false
        }
    }
}
