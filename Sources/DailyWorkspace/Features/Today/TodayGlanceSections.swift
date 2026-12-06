import DailyCore
import SwiftUI

/// Today's Projects card: the Luuna runtime's projects by name, each a way into its board. Read
/// from `lu projects` through `LuunaStore`; a failed or missing read says so, never "no projects".
struct TodayProjectsSection: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore

    static let shownLimit = 5

    var body: some View {
        TodaySection("Projects") {
            TodayLink("Projects", accessibilityLabel: "Open Projects") { navigation.section = .projects }
        } content: {
            if let records = luuna.projects.value, !records.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    let shown = Array(Self.sorted(records).prefix(Self.shownLimit).enumerated())
                    ForEach(shown, id: \.element.id) { index, record in
                        if index > 0 { Hairline() }
                        TodayProjectRow(record: record) {
                            projects.selectLuuna(LuunaProjectBinding(origin: luuna.origin, projectID: record.id))
                            navigation.projectTab = .board
                            navigation.section = .projects
                        }
                    }
                }
                if records.count > Self.shownLimit {
                    Text("\(records.count - Self.shownLimit) more in Projects")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                // A failed refresh keeps the last list: say it is stale, and when it was read.
                if luuna.projects.isShowingRetainedValue {
                    LuunaObservedNote(name: "Projects", observation: luuna.projects, origin: luuna.origin)
                }
            } else if luuna.projects.value != nil, luuna.projects.state.isSuccess {
                quiet("The runtime has no registered project.")
            } else {
                quiet(LuunaStatusWords.connection(luuna).text)
            }
        }
        .task {
            if luuna.projects.value == nil, !luuna.isRefreshing { await luuna.refresh() }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .padding(.vertical, Space.s1)
    }

    static func sorted(_ records: [LuunaProjectRecord]) -> [LuunaProjectRecord] {
        records.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct TodayProjectRow: View {
    let record: LuunaProjectRecord
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2) {
                ProjectSwatch(id: record.id)
                Text(verbatim: record.name)
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: Space.s2)
                Image(systemName: "arrow.up.right")
                    .iconRole(.caption)
                    .foregroundStyle(hovered ? Theme.ink : Theme.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.s2)
            .padding(.vertical, Space.s2Half)
            .surface(hovered ? Theme.softFill : .clear, radius: Radius.md)
            .padding(.horizontal, -Space.s2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help("Open the \(record.name) board")
        .accessibilityLabel("Open the \(record.name) board")
    }
}

/// A project's own colour as a small outlined square (the same wash everywhere the project appears).
struct ProjectSwatch: View {
    let id: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        shape.fill(Wash.stable(for: id).color)
            .overlay(shape.strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth))
            .frame(width: Metrics.markSize + Space.s1, height: Metrics.markSize + Space.s1)
            .accessibilityHidden(true)
    }
}

/// Today's Mail card: how many flagged and unread messages Mail reported, with "+" when the read
/// stopped at its cap or part of Mail could not be read, and the way into Mail. Mail off, unauthorised or unreadable each say so; the count is never
/// shown as zero for a source that was not read.
struct TodayMailSection: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var openLoops: OpenLoopsStore

    var body: some View {
        TodaySection("Mail") {
            TodayLink("Mail", accessibilityLabel: "Open Mail") { navigation.section = .mail }
        } content: {
            let summary = Self.summary(
                openLoops.observations[.mail], gmail: openLoops.observations[.gmail],
                mailEnabled: openLoops.mailEnabled, isRefreshing: openLoops.isRefreshing)
            VStack(alignment: .leading, spacing: Space.s1) {
                if let count = summary.count {
                    Text(verbatim: count)
                        .textRole(.metric, lineBox: false)
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                }
                Text(summary.words)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The card's count ("12", "100+") and its words, from Mail's and Gmail's observations and the Mail opt-in.
    /// With neither read, Mail's off, not allowed, being read or unreadable state says so in Open Loops' own words
    /// (`LoopSourceSummary`). A source that is on but could not be read makes the count a floor. Pure, for tests.
    static func summary(
        _ observation: SourceObservation<[OpenLoop]>?, gmail: SourceObservation<[OpenLoop]>? = nil,
        mailEnabled: Bool, isRefreshing: Bool = false
    ) -> (count: String?, words: String) {
        let mail = mailEnabled ? observation : nil
        let read = [mail, gmail].compactMap { $0 }.filter(\.state.isReadable)
        // Gmail that is not connected is off, like Mail that is not opted in; any other failure is missing messages.
        let gmailMissing = gmail.map { !$0.state.isReadable && $0.state != .unauthorized } ?? false
        guard !read.isEmpty else {
            let source = LoopSourceSummary(
                .mail, observation: observation, reminders: .authorized, mailEnabled: mailEnabled,
                isRefreshing: isRefreshing)
            let words = observation == nil && mailEnabled ? "\(source.state)" : source.detail
            // A connected Gmail that failed says why too, with its own fix, beside Mail's state.
            guard gmailMissing else { return (nil, words) }
            let failed = LoopSourceSummary(
                .gmail, observation: gmail, reminders: .authorized, mailEnabled: mailEnabled,
                isRefreshing: isRefreshing)
            return (nil, mailEnabled ? words + " " + failed.detail : failed.detail)
        }
        let count = read.reduce(0) { $0 + $1.value.count }
        let noun = count == 1 ? "flagged or unread message" : "flagged or unread messages"
        let caps = [MailOpenLoopReader.cappedIssue, GmailOpenLoopReader.cappedIssue]
        // Any issue other than a row cap, or a source that is on but unread, means the count is a floor.
        let unread = read.flatMap(\.state.issues).contains { !caps.contains($0) }
        // On but not read yet (nil while a read is pending) is unknown too, never an exact total.
        if mailEnabled, observation == nil {
            return ("\(count)+", noun + " read. Mail is still being read, so there may be more.")
        }
        let mailMissing = mailEnabled && observation?.state.isReadable == false
        if unread || mailMissing || gmailMissing {
            return ("\(count)+", noun + " read. Some of Mail could not be read, so there may be more.")
        }
        let capped = read.contains { !$0.state.issues.isEmpty }
        return ("\(count)\(capped ? "+" : "")", noun)
    }
}
