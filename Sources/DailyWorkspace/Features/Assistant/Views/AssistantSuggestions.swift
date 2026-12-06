import DailyCore
import SwiftUI

/// Starters fill and focus the question field. The person still chooses when to send.
struct AssistantSuggestions: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    var compact = false

    var body: some View {
        let questions = Self.questions(recentProject: Self.recentProject(projects.hubs?.value ?? []))
        VStack(alignment: compact ? .leading : .center, spacing: Space.s2) {
            Text("Try asking")
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.inkMuted)
                .accessibilityAddTraits(.isHeader)
            ChipFlow(spacing: Space.s2) {
                let shown = compact ? Array(questions.prefix(2)) : questions
                ForEach(shown, id: \.self) { question in
                    SuggestionChip(question: question) {
                        navigation.assistantDraft = question
                        navigation.assistantComposerFocus += 1
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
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

/// One starter question pill with crisp hover feedback.
struct SuggestionChip: View {
    let question: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: question)
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .background(
                    Capsule(style: .continuous)
                        .fill(hovered ? Theme.softFillHover : Theme.surfaceRaised)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(hovered ? Theme.border : Theme.edge, lineWidth: Metrics.borderWidth)
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help("Put this question in the field. Nothing is sent until you ask.")
        .accessibilityHint("Puts this question in the question field")
    }
}
