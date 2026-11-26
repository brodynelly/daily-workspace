import DailyCore
import SwiftUI

/// The project's goal (the note's first prose) at a readable measure. Collapsed, it shows its first paragraph
/// (at most four lines) and "Show more" when there is more, so it ends on a paragraph rather than mid-sentence
/// wherever it can. The hub reader bounds the goal it reads for every screen; when that bound cut it, "Show
/// more" reads the whole goal from the project note (`ProjectsStore.wholeGoal`).
struct ProjectGoalText: View {
    let hub: ProjectHub
    /// The goal as the hub reader returned it.
    let goal: String

    static let collapsedLines = 4

    @EnvironmentObject private var projects: ProjectsStore
    @State private var expanded = false
    @State private var whole: String?
    @State private var wholeUnreadable = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    /// True when the hub reader cut the goal at its length bound (it ends the cut with "…").
    static func wasCut(_ goal: String) -> Bool { goal.hasSuffix("…") }

    /// The collapsed text: the first paragraph.
    static func collapsed(_ goal: String) -> String {
        goal.components(separatedBy: "\n\n").first ?? goal
    }

    private var overflows: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(ProjectDetailCard.renderMarkdown(expanded ? whole ?? goal : Self.collapsed(goal)))
                .textRole(.body)
                .foregroundStyle(Theme.inkBody)
                .tint(Theme.accentText)
                .lineLimit(expanded ? nil : Self.collapsedLines)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    shownHeight = $0
                }
                .background(alignment: .topLeading) { measure }
            if expanded, wholeUnreadable {
                Text("The rest of the goal could not be read from \(hub.path). Open the note in Notes to read it.")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
            if expanded || overflows || Self.wasCut(goal) {
                Button(expanded ? "Show less" : "Show more", action: toggle)
                    .buttonStyle(.workspace(.text, size: .small))
                    .accessibilityHint(expanded ? "Shows the first lines of the goal" : "Shows the whole goal")
            }
        }
        .frame(maxWidth: Metrics.readingWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Goal")
    }

    /// The whole goal at the same width, never drawn: taller than the shown text means there is more to show.
    private var measure: some View {
        Text(ProjectDetailCard.renderMarkdown(goal))
            .textRole(.body)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                fullHeight = $0
            }
    }

    private func toggle() {
        expanded.toggle()
        guard expanded, Self.wasCut(goal), whole == nil, !wholeUnreadable else { return }
        let hub = hub
        Task {
            let read = await projects.wholeGoal(of: hub)
            if let read { whole = read } else { wholeUnreadable = true }
        }
    }
}
