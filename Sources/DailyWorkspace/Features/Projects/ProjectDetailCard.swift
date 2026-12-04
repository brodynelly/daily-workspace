import DailyCore
import SwiftUI

/// The selected project, resume-first: its goal, then where you left off (the reviewed restart record), its
/// decisions, its read-only Luuna binding and native work, its repositories, and last its facts (the project note's
/// path whole). Picking a project back up is this screen's job, so the record that says what to do next comes before
/// the metadata, as Linear puts a project's description and latest update above its properties. No in-content title:
/// the window title is the project. Associations are the only edits available here.
struct ProjectDetailCard: View {
    @EnvironmentObject private var projects: ProjectsStore

    var body: some View {
        if let detail = projects.detail {
            content(detail)
        } else {
            EmptyState(
                "No project selected",
                description: "Choose a project in the list to see its goal, repositories and work.",
                systemImage: AppSection.projects.symbol)
        }
    }

    private func content(_ detail: ProjectDetail) -> some View {
        let hub = detail.hub
        return VStack(alignment: .leading, spacing: Space.s5) {
            if let purpose = hub.purpose, !purpose.isEmpty {
                ProjectGoalText(hub: hub, goal: purpose)
            }
            ProjectRestartSection(slug: hub.slug)
            if !hub.decisions.isEmpty { decisions(hub.decisions) }
            LuunaProjectPanel(association: detail.association)
            ProjectRepositoriesPanel(detail: detail)
            Panel("Details", variant: .subpanel) { facts(hub) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func facts(_ hub: ProjectHub) -> some View {
        VStack(alignment: .leading, spacing: Space.s2Half) {
            ProjectFact("Project note") {
                PathText(
                    path: hub.path, url: projects.vaultRoot?.appendingPathComponent(hub.path), name: "project note")
            }
            ProjectFact("Folder") { Text(verbatim: hub.folder).font(TextRole.mono.font).textSelection(.enabled) }
            ProjectFact("Project key") {
                Text(verbatim: hub.projectKey).font(TextRole.mono.font).textSelection(.enabled)
            }
            if !hub.tags.isEmpty {
                ProjectFact("Tags") {
                    ChipFlow(spacing: Space.s1Half) { ForEach(hub.tags, id: \.self) { Tag($0) } }
                        .accessibilityElement(children: .combine)
                }
            }
            ProjectFact("Latest note") { Text(Self.latestNote(hub)) }
        }
    }

    private func decisions(_ items: [String]) -> some View {
        Panel("Decisions and unknowns", variant: .subpanel) {
            VStack(alignment: .leading, spacing: Space.s1Half) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        Text(verbatim: "•").foregroundStyle(Theme.inkMuted).accessibilityHidden(true)
                        Text(Self.renderMarkdown(item))
                            .foregroundStyle(Theme.inkBody)
                            .tint(Theme.accentText)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .textRole(.body, lineBox: false)
            .frame(maxWidth: Metrics.readingWidth, alignment: .leading)
        }
    }

    /// Format project prose without changing its source text. Only web links remain actionable; vault-relative,
    /// file and custom-scheme links are displayed as text rather than opening untrusted locations.
    static func renderMarkdown(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var rendered = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        let links = rendered.runs.compactMap { run -> (Range<AttributedString.Index>, URL)? in
            guard let url = run.link else { return nil }
            return (run.range, url)
        }
        for (range, url) in links {
            guard let scheme = url.scheme?.lowercased(),
                ["http", "https"].contains(scheme), url.host?.isEmpty == false
            else {
                rendered[range].link = nil
                continue
            }
        }
        return rendered
    }

    static func latestNote(_ hub: ProjectHub) -> String {
        guard let date = hub.latestNoteModified else {
            return hub.notes.isEmpty ? "No notes in notes/" : "Not dated"
        }
        let newest = hub.notes.first { $0.modified == date }?.title
        let day = date.formatted(date: .abbreviated, time: .omitted)
        return newest.map { "\(day) · \($0)" } ?? day
    }
}

/// One fact: the muted term right-aligned in the facts column, then its value, lined up with `FactRow` (the
/// restart record's facts in the same detail). The term is the value's accessibility label, so a value that holds
/// buttons (a path with Show in Finder) keeps them as separate controls.
struct ProjectFact<Value: View>: View {
    let term: String
    @ViewBuilder var value: Value

    init(_ term: String, @ViewBuilder value: () -> Value) {
        self.term = term
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FactColumns.gap) {
            Text(term)
                .foregroundStyle(Theme.inkMuted)
                .multilineTextAlignment(.trailing)
                .frame(width: Metrics.factsTerm, alignment: .trailing)
                .accessibilityHidden(true)
            value
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(term))
        }
        .textRole(.body, lineBox: false)
    }
}
