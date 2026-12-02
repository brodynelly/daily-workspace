import Combine
import DailyCore
import Foundation

// The Feed page's wiring: project hubs add their titles and tags to the interests the feed is ranked by, and the
// page's catch-up items read the stores that own each count.
extension AppModel {
    func observeFeed() {
        // `@Published` emits before the value changes, so the sink uses the emitted hubs. The subscription lives
        // with the Assistant's, for the model's lifetime.
        projects.$hubs
            .map { $0?.value ?? [] }
            .removeDuplicates()
            .sink { [weak self] hubs in
                self?.feed.setProjectInterests(titles: hubs.map(\.title), tags: hubs.flatMap(\.tags))
            }
            .store(in: &assistantSubscriptions)
    }

    /// The project hubs as activity records: the newest change to the hub, its notes or its state note.
    var projectActivity: [ProjectActivity] {
        guard let hubs = projects.hubs, hubs.state.isReadable else { return [] }
        return hubs.value.map { hub in
            let last = [hub.modified, hub.latestNoteModified, hub.state?.modified].compactMap { $0 }.max()
            return ProjectActivity(slug: hub.slug, title: hub.title, path: hub.path, lastActivity: last)
        }
    }

    /// Show a project hub on the Projects screen.
    func openProject(_ slug: String) {
        navigation.section = .projects
        projects.select(slug)
    }
}
