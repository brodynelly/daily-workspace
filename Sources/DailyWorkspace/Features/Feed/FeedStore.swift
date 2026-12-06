import AppKit
import DailyCore
import Foundation

/// The Feed page's state: each public source's latest observation, the ranked list built from them, read marks
/// and the reading list. Sources are fetched in parallel, one refresh at a time; a cancelled refresh changes nothing,
/// and a failed source keeps its last good read (shown as stale, never as empty).
@MainActor
final class FeedStore: ObservableObject {
    @Published private(set) var settings: FeedSettings
    /// feed.json exists but could not be read; the defaults are in use.
    @Published private(set) var settingsUnreadable = false
    @Published private(set) var observations: [String: SourceObservation<[FeedEntry]>] = [:]
    /// Every enabled source's entries, ranked for the current interests.
    @Published private(set) var ranked: [RankedFeedEntry] = []
    /// Configured interests followed by the project hubs' titles and tags.
    @Published private(set) var interests: [String] = []
    @Published private(set) var read: Set<String> = []
    @Published private(set) var saved: [FeedEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastRefresh: Date?
    /// The cache or read marks could not be loaded or saved.
    @Published private(set) var storageError: String?

    /// A refresh older than this is due when the page opens.
    static let staleAfter: TimeInterval = 30 * 60

    private let fetcher: FeedFetching
    private let persistence: FeedPersisting
    private let now: () -> Date
    private var state = FeedState()
    /// False while an existing feed-state.json could not be read: writing then would replace the reading list.
    private var canPersist = true
    private var projectTitles: [String] = []
    private var projectTags: [String] = []

    init(fetcher: FeedFetching, persistence: FeedPersisting, now: @escaping () -> Date = Date.init) {
        self.fetcher = fetcher
        self.persistence = persistence
        self.now = now
        let settingsRead = persistence.loadSettings()
        settings = settingsRead.settings
        settingsUnreadable = settingsRead.isUnreadable
        loadState()
        for (id, cached) in state.cache {
            let readState: SourceState = cached.entries.isEmpty ? .empty : .populated
            observations[id] = SourceObservation(state: readState, value: cached.entries, observedAt: cached.fetchedAt)
        }
        lastRefresh = state.cache.values.map(\.fetchedAt).max()
        rerank()
    }

    var enabledSources: [FeedSource] { settings.sources.filter(\.enabled) }

    var needsRefresh: Bool {
        guard let lastRefresh else { return true }
        return now().timeIntervalSince(lastRefresh) > Self.staleAfter
    }

    func source(for entry: FeedEntry) -> FeedSource? {
        settings.sources.first { $0.id == entry.sourceID }
    }

    func isSaved(_ entry: FeedEntry) -> Bool { saved.contains { $0.id == entry.id } }

    // MARK: Interests

    /// Project hubs add their titles and tags to the configured interests.
    func setProjectInterests(titles: [String], tags: [String]) {
        guard titles != projectTitles || tags != projectTags else { return }
        projectTitles = titles
        projectTags = tags
        rerank()
    }

    // MARK: Refresh

    /// Re-read feed.json and fetch every enabled source in parallel. A cancelled refresh changes nothing.
    func refresh() async {
        guard !isRefreshing, !Task.isCancelled else { return }
        let settingsRead = persistence.loadSettings()
        let started = now()
        let sources = settingsRead.settings.sources.filter(\.enabled)
        let fetcher = fetcher
        isRefreshing = true
        let results = await withTaskGroup(of: (String, SourceObservation<[FeedEntry]>).self) { group in
            for source in sources {
                group.addTask { (source.id, await Self.read(source, fetcher: fetcher, at: started)) }
            }
            var all: [String: SourceObservation<[FeedEntry]>] = [:]
            for await (id, observation) in group { all[id] = observation }
            return all
        }
        isRefreshing = false
        guard !Task.isCancelled else { return }
        if !canPersist { loadState() }
        settings = settingsRead.settings
        settingsUnreadable = settingsRead.isUnreadable
        apply(results, at: started, sources: sources)
    }

    private func apply(_ results: [String: SourceObservation<[FeedEntry]>], at date: Date, sources: [FeedSource]) {
        let ids = Set(sources.map(\.id))
        var next = observations.filter { ids.contains($0.key) }
        for (id, observation) in results {
            next[id] = observation.following(next[id])
            if observation.state.isReadable {
                state.cache[id] = FeedState.CachedSource(fetchedAt: date, entries: observation.value)
            }
        }
        state.cache = state.cache.filter { ids.contains($0.key) }
        observations = next
        lastRefresh = date
        rerank()
        persist()
    }

    nonisolated static func read(
        _ source: FeedSource, fetcher: FeedFetching, at date: Date
    ) async -> SourceObservation<[FeedEntry]> {
        do {
            let data = try await fetcher.fetch(source.url)
            let parsed = try FeedParser.parse(data, sourceID: source.id)
            return SourceObservation(
                state: .readable(count: parsed.entries.count, issues: []), value: parsed.entries, observedAt: date)
        } catch {
            return SourceObservation(state: sourceState(for: error), value: [], observedAt: date)
        }
    }

    nonisolated static func sourceState(for error: Error) -> SourceState {
        switch error {
        case FeedFetchError.insecure:
            return .refused(reason: "only https feeds are read")
        case FeedFetchError.http(let status):
            return .unavailable(reason: "the server answered \(status)")
        case FeedFetchError.tooLarge:
            return .unavailable(reason: "the feed is larger than 4 MB")
        case is FeedParseError:
            return .unavailable(reason: "this is not an RSS or Atom feed")
        case let error as URLError:
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return .unavailable(reason: "offline")
            case .timedOut: return .unavailable(reason: "timed out")
            case .cannotFindHost, .dnsLookupFailed: return .unavailable(reason: "host not found")
            default: return .unavailable(reason: "could not connect")
            }
        default:
            return .unavailable(reason: "could not be read")
        }
    }

    // MARK: Read marks and the reading list

    func markRead(_ entry: FeedEntry) {
        guard read.insert(entry.id).inserted else { return }
        state.read = read
        persist()
    }

    func markAllRead(_ entries: [FeedEntry]) {
        let before = read.count
        read.formUnion(entries.map(\.id))
        guard read.count != before else { return }
        state.read = read
        persist()
    }

    /// The reading list changes only once the change is on disk, so Saved never shows an item a relaunch would lose.
    func toggleSaved(_ entry: FeedEntry) {
        guard canPersist else { return reportUnreadableState() }
        var next = saved
        if let index = next.firstIndex(where: { $0.id == entry.id }) {
            next.remove(at: index)
        } else {
            next.insert(entry, at: 0)
        }
        var proposed = state
        proposed.read = read
        proposed.saved = next
        do {
            try persistence.saveState(proposed)
        } catch {
            let action = isSaved(entry) ? "removed from saved" : "saved"
            storageError = "The story could not be \(action)."
            Log.app.error("Feed reading list could not be saved: \(Log.code(error), privacy: .public)")
            return
        }
        state = proposed
        saved = next
        storageError = nil
    }

    /// Show feed.json in Finder (or the app folder when it does not exist yet), to edit sources and interests.
    func revealSettings(in directory: WorkspaceDirectory) {
        let file = directory.feedSettingsURL
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(directory.url)
        }
    }

    // MARK: Private

    private func rerank() {
        interests = FeedInterests.terms(
            configured: settings.interests, projectTitles: projectTitles, projectTags: projectTags)
        let sources = enabledSources
        let entries = sources.flatMap { observations[$0.id]?.value ?? [] }
        let ranker = FeedRanker(interests: interests, now: now())
        ranked = ranker.rank(entries, sources: sources, maxAge: Double(settings.maxAgeDays) * 86_400)
    }

    /// Load feed-state.json. On failure nothing is written until a later load succeeds, so the file on disk, and the
    /// reading list in it, is never replaced by an empty one.
    private func loadState() {
        do {
            let loaded = try persistence.loadState()
            let marks = read
            state = loaded
            state.read.formUnion(marks)
            read = state.read
            saved = state.saved
            if !canPersist { storageError = nil }
            canPersist = true
        } catch {
            canPersist = false
            reportUnreadableState()
            Log.app.error("Feed state could not be read: \(Log.code(error), privacy: .public)")
        }
    }

    private func reportUnreadableState() {
        storageError = "The feed cache could not be read, so read marks and saved items are not being saved."
    }

    private func persist() {
        guard canPersist else { return reportUnreadableState() }
        state.read = read
        state.saved = saved
        state.pruneRead()
        read = state.read
        do {
            try persistence.saveState(state)
            storageError = nil
        } catch {
            storageError = "Read marks and saved items could not be saved."
            Log.app.error("Feed state could not be saved: \(Log.code(error), privacy: .public)")
        }
    }
}
