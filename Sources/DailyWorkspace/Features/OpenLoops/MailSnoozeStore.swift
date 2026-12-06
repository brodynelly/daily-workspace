import DailyCore
import Foundation

/// The Mail screen's snoozes (`MailSnoozes`), saved in `mail-snoozes.json`. "Snoozed" appears only after the save.
@MainActor
final class MailSnoozeStore: ObservableObject {
    @Published private(set) var snoozes = MailSnoozes()
    /// Why the last load or save failed, in a sentence; nil when it worked.
    @Published private(set) var problem: String?
    /// Moves on when a snooze wakes, so lists that hide snoozed messages show it again.
    @Published private(set) var tick = Date()

    private let file: MailSnoozeFile?
    /// False after a failed load: saving then would replace snoozes that could not be read.
    private var loaded = true
    nonisolated(unsafe) private var timer: Timer?

    /// `directory` nil keeps snoozes in memory only (previews and tests).
    init(directory: WorkspaceDirectory?) {
        file = directory.map(MailSnoozeFile.init)
        do {
            snoozes = try file?.load().pruned(now: Date()) ?? MailSnoozes()
        } catch {
            problem = "Snoozes could not be read, so new ones are not saved: \(error.localizedDescription)"
            loaded = false
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick = Date() }
        }
    }

    deinit { timer?.invalidate() }

    func hides(_ loop: OpenLoop) -> Bool { snoozes.hides(loop.id, now: tick) }

    func wake(of loop: OpenLoop) -> Date? { hides(loop) ? snoozes.until[loop.id] : nil }

    /// Snoozes `loop` until `date`, or wakes it when `date` is nil. Returns what happened, once it is on disk.
    @discardableResult
    func snooze(_ loop: OpenLoop, until date: Date?) -> String {
        guard loaded else { return problem ?? "Snoozes could not be read." }
        var next = snoozes.pruned(now: Date())
        next.until[loop.id] = date
        do {
            try file?.save(next)
            snoozes = next
            tick = Date()
            problem = nil
            return date.map { "Snoozed until \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "Unsnoozed."
        } catch {
            problem = "The snooze was not saved: \(error.localizedDescription)"
            return problem ?? ""
        }
    }
}
