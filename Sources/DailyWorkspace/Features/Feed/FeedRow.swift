import DailyCore
import SwiftUI

/// One story: its title (opens the link and marks it read), the matched interests, source and age, a two-line
/// summary, and save and ask actions. Read stories stay listed in muted ink.
struct FeedRow: View {
    let item: RankedFeedEntry
    let sourceTitle: String?
    let ask: (FeedEntry) -> Void

    @EnvironmentObject private var feed: FeedStore
    @Environment(\.openURL) private var openURL

    private var entry: FeedEntry { item.entry }
    private var isRead: Bool { feed.read.contains(entry.id) }
    private var isSaved: Bool { feed.isSaved(entry) }

    var body: some View {
        RecordRow {
            HStack(alignment: .top, spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.s1Half) {
                    title
                    if !entry.summary.isEmpty {
                        Text(verbatim: entry.summary)
                            .textRole(.bodySmall, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    chips
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
        }
        .contextMenu { menu }
    }

    // MARK: Parts

    @ViewBuilder private var title: some View {
        let text = Text(verbatim: entry.title)
            .textRole(.body, lineBox: false)
            .foregroundStyle(isRead ? Theme.inkMuted : Theme.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        if entry.link != nil {
            Button(action: open) { text }
                .buttonStyle(.plain)
                .help(entry.link?.host.map { "Open on \($0)" } ?? "Open")
                .accessibilityHint("Opens in your browser and marks the story read")
        } else {
            text
        }
    }

    private var chips: some View {
        HStack(spacing: Space.s2) {
            if item.kind == .lesson { Tag("lesson") }
            Text(verbatim: meta)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
            ForEach(item.matches.prefix(3), id: \.self) { Tag($0) }
        }
    }

    private var meta: String {
        var parts = [sourceTitle ?? entry.sourceID]
        if let published = entry.published {
            parts.append(published.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    private var actions: some View {
        HStack(spacing: Space.s1) {
            RowIconButton(
                symbol: isSaved ? "bookmark.fill" : "bookmark",
                label: isSaved ? "Remove “\(entry.title)” from saved" : "Save “\(entry.title)” for later"
            ) { feed.toggleSaved(entry) }
            RowIconButton(symbol: "sparkles", label: "Ask the Assistant how this relates to your projects") {
                ask(entry)
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if entry.link != nil { Button("Open in browser", action: open) }
        Button(isSaved ? "Remove from saved" : "Save for later") { feed.toggleSaved(entry) }
        if !isRead { Button("Mark read") { feed.markRead(entry) } }
        Button("Ask the Assistant") { ask(entry) }
    }

    private func open() {
        guard let link = entry.link else { return }
        openURL(link)
        feed.markRead(entry)
    }
}
