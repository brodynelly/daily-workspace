import DailyCore
import SwiftUI

/// The top of the Feed page: what is waiting in the person's own workspace (reviews, overdue loops, projects to
/// pick up), then today's habit. Each item names its source and opens where it lives.
struct FeedCatchUpPanel: View {
    @ObservedObject var changes: VaultChanges

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var loops: OpenLoopsStore
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        let items = FeedCatchUp.items(
            projects: model.projectActivity, pendingReviews: changes.pending.count,
            overdue: loops.counts.overdueBySource, now: Date())
        Panel("Catch up", description: "From your own workspace, then one habit for today.") {
            if !items.isEmpty { StatusBadge("\(items.count)", tone: .attention) }
        } content: {
            if items.isEmpty {
                Text("No reviews, overdue loops or idle projects in the sources that could be read.")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            } else {
                RecordList(variant: .rows) {
                    ForEach(items) { item in
                        RecordRow(title: item.title, meta: "\(item.detail) · \(item.source)", action: { run(item) }) {
                            Image(systemName: item.symbol)
                                .iconRole(.leading)
                                .foregroundStyle(Theme.inkBody)
                                .accessibilityHidden(true)
                        } trailing: {
                            Image(systemName: "chevron.right")
                                .iconRole(.disclosure)
                                .foregroundStyle(Theme.inkMuted)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            Hairline()
            lesson(FeedLesson.lesson(for: model.dayTick))
        }
    }

    private func lesson(_ lesson: FeedLesson) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Image(systemName: "lightbulb")
                    .iconRole(.inline)
                    .foregroundStyle(Theme.accentText)
                    .accessibilityHidden(true)
                Text(lesson.title)
                    .textRole(.label, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let keys = shortcut(for: lesson) { Kbd(keys) }
            }
            Text(lesson.body)
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkBody)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mutedSurface(radius: Radius.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today's habit: \(lesson.title)")
    }

    /// The lesson's shortcut as currently bound, or nil when it has none or the person cleared it.
    private func shortcut(for lesson: FeedLesson) -> String? {
        guard let id = lesson.shortcutID,
            let binding = KeyboardShortcutCatalog.binding(for: id, preferences: preferences)
        else { return nil }
        return KeyboardShortcutCatalog.label(for: binding)
    }

    private func run(_ item: CatchUpItem) {
        switch item.action {
        case .openProject(let slug): model.openProject(slug)
        case .go(let section): model.navigation.section = section
        }
    }
}
