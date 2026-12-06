import DailyCore
import SwiftUI

/// Questions to start from while the conversation is empty, as chat assistants offer starters under an empty
/// thread, each an outlined Playroom pill on its own wash. Choosing one only fills the question field and focuses it: nothing is sent until the person asks, so
/// the provider disclosure under the field still comes first.
struct AssistantSuggestions: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    var compact = false

    var body: some View {
        let questions = Self.questions(recentProject: Self.recentProject(projects.hubs?.value ?? []))
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Try asking")
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.inkMuted)
                .accessibilityAddTraits(.isHeader)
            ChipFlow(spacing: Space.s2) {
                let shown = compact ? Array(questions.prefix(2)) : questions
                ForEach(Array(shown.enumerated()), id: \.element) { index, question in
                    Button {
                        navigation.assistantDraft = question
                        navigation.assistantComposerFocus += 1
                    } label: {
                        Text(verbatim: question)
                            .textRole(.bodySmall, lineBox: false)
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, Space.s2Half)
                            .padding(.vertical, Space.s1Half)
                            .background(Capsule().fill(Wash.ordered(index).color))
                            .overlay(Capsule().strokeBorder(Theme.edge, lineWidth: Metrics.edgeWidth / 2))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Put this question in the field. Nothing is sent until you ask.")
                    .accessibilityHint("Puts this question in the question field")
                }
            }
        }
        .padding(.leading, compact ? 0 : Metrics.iconSize + Space.s3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested questions")
    }

    /// The starters: what is due and on the calendar, where you left off on the most recently updated project (or
    /// which projects moved, without one), and today's note.
    static func questions(recentProject: String?) -> [String] {
        [
            "What needs me today?",
            "What's on my calendar today?",
            recentProject.map { "Where did I leave off on \($0)?" } ?? "Which projects did I touch this week?",
            "Summarize today's note.",
        ]
    }

    /// The title of the project whose notes changed last, or nil without a dated project.
    static func recentProject(_ hubs: [ProjectHub]) -> String? {
        mostRecent(hubs.map { (title: $0.title, date: $0.latestNoteModified ?? $0.modified) })
    }

    /// The title with the latest date; undated titles never win.
    static func mostRecent(_ items: [(title: String, date: Date?)]) -> String? {
        items.compactMap { item in item.date.map { (item.title, $0) } }.max { $0.1 < $1.1 }?.0
    }
}
