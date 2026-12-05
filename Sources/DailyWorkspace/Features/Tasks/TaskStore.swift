import DailyCore
import Foundation

protocol TaskPersisting {
    func load() throws -> TaskList
    func save(_ list: TaskList) throws
}

extension TaskPersistence: TaskPersisting {}

/// App-owned tasks plus their persistence and undo. Transitions themselves live in `TaskList`.
@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks = TaskList()
    @Published private(set) var message: String?
    @Published private(set) var recentlyDeleted: TaskItem?
    /// Why `tasks.json` could not be loaded at launch, if it could not.
    @Published private(set) var loadError: String?

    private let persistence: TaskPersisting?

    init(makePersistence: () throws -> TaskPersisting) {
        var store: TaskPersisting?
        do {
            // Persistence goes live only after a successful load, so an unreadable file is never overwritten.
            let made = try makePersistence()
            tasks = try made.load()
            store = made
        } catch {
            Log.tasks.error(
                "Tasks could not be loaded: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            let reason = "Tasks could not be loaded: \(error.localizedDescription)"
            message = reason
            loadError = reason
        }
        persistence = store
    }

    /// Add a task. Returns true only when it was saved; an unsaved add is rolled back and reported.
    @discardableResult
    func add(title: String, due: LocalDay?) -> Bool {
        var added = false
        return commit { added = $0.add(title: title, due: due) != nil } && added
    }

    func toggle(_ task: TaskItem) {
        commit { list in
            if task.isCompleted { list.reopen(id: task.id) } else { list.complete(id: task.id) }
        }
    }

    /// Edit a task. Returns true only when the edit is on disk; an unsaved edit is rolled back and reported, and a
    /// task deleted meanwhile is refused.
    @discardableResult
    func edit(id: UUID, title: String, due: LocalDay?, noteLink: String?) -> Bool {
        guard tasks.items.contains(where: { $0.id == id }) else {
            message = "This task no longer exists."
            return false
        }
        return commit { $0.edit(id: id, title: title, due: due, noteLink: noteLink) }
    }

    func link(_ task: TaskItem, toNote path: String) {
        edit(id: task.id, title: task.title, due: task.due, noteLink: path)
    }

    func delete(_ task: TaskItem) {
        var removed: TaskItem?
        if commit({ removed = $0.remove(id: task.id) }) { recentlyDeleted = removed }
    }

    func undoDelete() {
        guard let item = recentlyDeleted else { return }
        if commit({ $0.restore(item) }) { recentlyDeleted = nil }
    }

    func dismissUndo() { recentlyDeleted = nil }

    /// Apply `change` and save. On failure the list is restored, so the screen never shows a change that
    /// would vanish on relaunch. Returns true when the change is on disk.
    @discardableResult
    private func commit(_ change: (inout TaskList) -> Void) -> Bool {
        var next = tasks
        change(&next)
        guard next != tasks else { return true }
        guard let persistence else {
            message = "Tasks are not being saved: storage is unavailable."
            return false
        }
        do {
            try persistence.save(next)
        } catch {
            Log.tasks.error(
                "Tasks could not be saved: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            message = "Tasks could not be saved: \(error.localizedDescription)"
            return false
        }
        tasks = next
        message = nil
        return true
    }
}
