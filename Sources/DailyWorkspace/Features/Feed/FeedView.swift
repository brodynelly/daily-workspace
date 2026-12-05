import DailyCore
import SwiftUI

/// Which slice of the feed the list shows.
enum FeedFilter: String, CaseIterable, Identifiable {
    case forYou, latest, lessons, saved

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forYou: return "For you"
        case .latest: return "Latest"
        case .lessons: return "Lessons"
        case .saved: return "Saved"
        }
    }

    var help: String {
        switch self {
        case .forYou: return "Stories ranked for your projects and interests"
        case .latest: return "Stories newest first"
        case .lessons: return "Lessons and how-tos"
        case .saved: return "Stories you saved for later"
        }
    }

    /// The entries this filter shows, in its order. Saved items keep the order they were saved in.
    func apply(
        to ranked: [RankedFeedEntry], saved: [FeedEntry], read: Set<String>, unreadOnly: Bool
    ) -> [RankedFeedEntry] {
        let shown: [RankedFeedEntry]
        switch self {
        case .forYou:
            shown = ranked.filter { $0.kind == .news }
        case .latest:
            shown = ranked.filter { $0.kind == .news }.sorted {
                ($0.entry.published ?? .distantPast) > ($1.entry.published ?? .distantPast)
            }
        case .lessons:
            shown = ranked.filter { $0.kind == .lesson }
        case .saved:
            let byID = Dictionary(ranked.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            shown = saved.map { byID[$0.id] ?? RankedFeedEntry(entry: $0, kind: .news, score: 0, matches: []) }
        }
        guard unreadOnly, self != .saved else { return shown }
        return shown.filter { !read.contains($0.id) }
    }
}

/// Feed: public AI news and lessons ranked for the person's projects and interests, with catch-up items from their
/// own workspace on top. Feed text is public and untrusted; it reaches the Assistant only when the person asks.
struct FeedView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var feed: FeedStore
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var assistant: AssistantSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter = FeedFilter.forYou
    @State private var unreadOnly = false
    @State private var shownCount = Self.pageSize

    private static let pageSize = 12

    var body: some View {
        Page {
            feedback
            FeedCatchUpPanel(changes: model.vaultChanges)
            stories
            sources
        }
        .screenTitle(AppSection.feed.title, subtitle: meta)
        .screenToolbar { headerActions }
        .task {
            if feed.needsRefresh { await feed.refresh() }
        }
        .onChange(of: filter) { _, _ in shownCount = Self.pageSize }
    }

    // MARK: Header

    private var meta: String? {
        let count = feed.enabledSources.count
        let sources = count == 1 ? "1 source" : "\(count) sources"
        guard let last = feed.lastRefresh else { return sources }
        return "\(sources) · updated \(ObservedSource.time(last))"
    }

    @ViewBuilder private var headerActions: some View {
        Button {
            Task { await feed.refresh() }
        } label: {
            Label(feed.isRefreshing ? "Refreshing" : "Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(feed.isRefreshing)
        .help("Fetch every source again")
        Button(action: brief) {
            Label("Brief me", systemImage: "sparkles")
        }
        .disabled(unreadNews.isEmpty || assistant.isStreaming)
        .help(briefHelp)
    }

    private var briefHelp: String {
        guard assistant.isEnabled else { return "Turn on the Assistant in Settings → AI to get a briefing" }
        return "Ask the Assistant which unread stories matter for your projects"
    }

    @ViewBuilder private var feedback: some View {
        if feed.settingsUnreadable {
            Callout("feed.json could not be read, so the default sources are shown.", tone: .attention)
        }
        if let error = feed.storageError { Callout(error, tone: .danger) }
    }

    // MARK: Stories

    private var unreadNews: [RankedFeedEntry] {
        feed.ranked.filter { $0.kind == .news && !feed.read.contains($0.id) }
    }

    private var stories: some View {
        let all = filter.apply(to: feed.ranked, saved: feed.saved, read: feed.read, unreadOnly: unreadOnly)
        let shown = Array(all.prefix(shownCount))
        return Panel("Stories", description: interestsLine, variant: .plain) {
            if filter != .saved, !all.isEmpty {
                Button("Mark all read") { feed.markAllRead(all.map(\.entry)) }.buttonStyle(.text)
            }
        } content: {
            ChipFlow(spacing: Space.s3) {
                PillTabs(options: FeedFilter.allCases, selection: $filter, title: \.title, help: \.help)
                Toggle(isOn: $unreadOnly) { Text("Unread only") }.toggleStyle(.quiet).disabled(filter == .saved)
            }
            if shown.isEmpty {
                emptyStories.washCard(.sky)
            } else {
                LazyVGrid(columns: KnowledgeLayout.columns, alignment: .leading, spacing: Space.s3) {
                    ForEach(shown) { item in
                        FeedRow(item: item, sourceTitle: feed.source(for: item.entry)?.title, ask: ask)
                    }
                }
                .animation(Motion.stateChange(reduceMotion: reduceMotion), value: shown.map(\.id))
                if all.count > shown.count {
                    Button("Show \(min(Self.pageSize, all.count - shown.count)) more") {
                        shownCount += Self.pageSize
                    }
                    .buttonStyle(.workspace(.secondary, size: .small))
                }
            }
        }
    }

    private var interestsLine: String? {
        guard !feed.interests.isEmpty else { return nil }
        return "Ranked for " + feed.interests.prefix(8).joined(separator: ", ")
            + (feed.interests.count > 8 ? " and \(feed.interests.count - 8) more." : ".")
    }

    @ViewBuilder private var emptyStories: some View {
        switch filter {
        case .saved:
            EmptyState("Nothing saved", description: "Save a story with its bookmark to read it later.")
        case _ where feed.isRefreshing && feed.ranked.isEmpty:
            EmptyState("Fetching your sources…")
        case _ where feed.ranked.isEmpty && feed.observations.values.contains(where: { !$0.state.isReadable }):
            EmptyState("No stories could be read", description: "Check each source's state below, then refresh.")
        case _ where feed.ranked.isEmpty:
            EmptyState("No stories yet", description: "Refresh to fetch your sources.")
        default:
            EmptyState(unreadOnly ? "All caught up" : "Nothing in this view", description: "Try another filter.")
        }
    }

    // MARK: Sources

    private var sources: some View {
        Panel(
            "Sources", description: "Public RSS and Atom feeds. Nothing about you is sent when they are fetched.",
            wash: .mint
        ) {
            Button("Edit sources") { feed.revealSettings(in: model.directory) }
                .buttonStyle(.text)
                .help("Show feed.json in Finder to add, weight or turn off sources and interests")
        } content: {
            VStack(alignment: .leading, spacing: Space.s2) {
                ForEach(feed.enabledSources) { source in
                    let observation = feed.observations[source.id]
                    let count = observation?.value.count ?? 0
                    ObservedSourceLine(
                        status: ObservedSource(
                            source.title, observation: observation,
                            summary: count == 1 ? "1 item" : "\(count) items"))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Source status")
        }
    }

    // MARK: Assistant

    private func brief() {
        let items = Array(unreadNews.prefix(8))
        let pairs = feed.settings.sources.map { ($0.id, $0.title) }
        let titles = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        let prompt = FeedBriefing.prompt(for: items, sourceTitles: titles, interests: feed.interests)
        handOff(prompt)
    }

    private func ask(_ entry: FeedEntry) {
        handOff(FeedBriefing.question(about: entry, source: feed.source(for: entry)?.title))
    }

    /// Sends at once when the Assistant is on and idle. When it cannot start (off, busy, no key), the question
    /// waits in the sidebar's composer instead of being lost.
    private func handOff(_ prompt: String) {
        navigation.showingAssistantPanel = true
        let wasBusy = assistant.isStreaming
        if assistant.isEnabled, !wasBusy { assistant.send(prompt) }
        if wasBusy || !assistant.isStreaming { navigation.assistantDraft = prompt }
    }
}
