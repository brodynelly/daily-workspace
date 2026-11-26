import DailyCore
import SwiftUI

/// The conversation's details, shown in the window inspector (`AssistantDetailsInspector`): this conversation's
/// questions, newest first, every path its answers read, agent runs, and where you left off on a project.
struct AssistantRail: View {
    @EnvironmentObject private var assistant: AssistantSession
    @Binding var reveal: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AssistantDetailsSection("This conversation") { questions }
            let paths = ToolCitation.unique(assistant.turns.flatMap(\.citations)).filter { $0.kind == .path }
            if !paths.isEmpty {
                Divider()
                AssistantDetailsSection("Read in this conversation") {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        ForEach(paths, id: \.self) { ReadSourceRow(path: $0.value) }
                    }
                }
            }
            Divider()
            AssistantNativeRuns()
            Divider()
            RestartDraftControl()
        }
    }

    @ViewBuilder private var questions: some View {
        if assistant.turns.isEmpty {
            Text("Questions you ask appear here. Nothing is kept after you start over or quit.")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(assistant.turns.reversed()) { turn in
                    QuestionRow(turn: turn) { reveal = turn.id }
                }
            }
            .padding(.horizontal, -Space.s1Half)
        }
    }
}

/// One section of the conversation details: a small heading, then its content.
struct AssistantDetailsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(title)
                .textRole(.bodyStrong, lineBox: false)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.s3)
        .accessibilityElement(children: .contain)
    }
}

/// A question of this conversation: choosing it scrolls the transcript to it.
private struct QuestionRow: View {
    let turn: AssistantTurn
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: turn.question)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .monospacedDigit()
            }
            .padding(.horizontal, Space.s1Half)
            .padding(.vertical, Space.s1Half)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm + 2, style: .continuous).fill(hovered ? Theme.fill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(turn.question)
        .accessibilityLabel(Text(verbatim: turn.question))
        .accessibilityValue(Text(meta))
        .accessibilityHint("Shows this question in the conversation")
    }

    private var meta: String {
        let time = turn.askedAt.formatted(date: .omitted, time: .shortened)
        let lookups = turn.toolCalls.count == 1 ? "1 lookup" : "\(turn.toolCalls.count) lookups"
        return "\(time) · \(lookups)"
    }
}

/// A path the conversation read: its name, the whole path under it (selectable), and Open for a note.
private struct ReadSourceRow: View {
    let path: String

    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: "doc.text")
                .font(.system(size: 11))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: AnswerSources.name(forPath: path, among: [path]))
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: path)
                    .font(.system(size: TextRole.caption.size, design: .monospaced))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if CitationRow.opensInNotes(path) {
                Button("Open") { model.openNote(path) }
                    .buttonStyle(.workspace(.quiet, size: .small))
                    .help("Open \(path) in Notes")
            }
        }
    }
}

/// Agent runs of the project bound to the runtime: kept apart from the Assistant conversation and from ticket
/// status (a run's state never closes a ticket).
struct AssistantNativeRuns: View {
    @EnvironmentObject private var work: LuunaWorkStore
    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        AssistantDetailsSection("Agent runs") {
            VStack(alignment: .leading, spacing: Space.s2) {
                if let binding = work.observedProjectBinding {
                    Text(verbatim: "Project \(binding.projectID) · runtime \(binding.origin.description)")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .textSelection(.enabled)
                } else {
                    Text("Choose a project linked to Luuna in Projects to see its runs.")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LuunaObservedNote(name: "Runs", observation: work.runs, origin: luuna.origin)
                if work.runs.state == .empty {
                    Text("No runs in this project.")
                        .textRole(.bodySmall, lineBox: false)
                }
                if let records = work.runs.value {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(records) { run in
                            RunRow(run: run, selected: work.selectedRunID == run.id) {
                                work.selectRun(run.id)
                                work.followSelectedRun()
                                Task { await work.refreshSelectedRun() }
                            }
                        }
                    }
                    .padding(.horizontal, -Space.s1Half)
                }
                if work.selectedRunID != nil {
                    LuunaObservedNote(name: "The selected run", observation: work.selectedRun, origin: luuna.origin)
                    if let detail = work.selectedRun.value { SelectedRunFacts(run: detail) }
                    AssistantRunEvents(follower: work.follower, origin: luuna.origin)
                }
            }
        }
    }
}

/// One run, as the Projects board shows it: its id (`ShortId`, the whole id in its tooltip, accessibility value
/// and copy) and its native state, verbatim with its tone. Follow selects it and follows its events.
private struct RunRow: View {
    let run: LuunaRunRecord
    let selected: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.s2) {
            ShortId(run.id, kind: "agent run id")
            StatusBadge(run.state.rawValue, tone: LuunaStatusWords.tone(forNative: run.state))
            Spacer(minLength: Space.s2)
            Button(selected ? "Following" : "Follow", action: action)
                .buttonStyle(.workspace(.quiet, size: .small))
                .help(selected ? "Read this run's events again" : "Follow this run's events")
                .accessibilityLabel(selected ? "Follow this run again" : "Follow this run")
        }
        .padding(Space.s1Half)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm + 2, style: .continuous)
                .fill(selected ? Theme.fill : .clear)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The selected run's facts: its id and native state, and the ticket it relates to, which its state never closes.
private struct SelectedRunFacts: View {
    let run: LuunaRunRecord

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(spacing: Space.s1Half) {
                Text("Selected run").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                ShortId(run.id, kind: "agent run id")
                StatusBadge(run.state.rawValue, tone: LuunaStatusWords.tone(forNative: run.state))
            }
            if let ticketID = run.ticketID {
                HStack(spacing: Space.s1Half) {
                    Text("Related ticket").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                    ShortId(ticketID, kind: "ticket id")
                }
                Text("A run's state does not close its ticket.")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
    }
}

/// Follow events are a bounded local projection; no text is sent to the Assistant model.
private struct AssistantRunEvents: View {
    @ObservedObject var follower: LuunaRunFollower
    let origin: LuunaOrigin

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if follower.isFollowing { Text("Following run events…").textRole(.caption, lineBox: false) }
            if !follower.isFollowing || follower.events.state != .unavailable(.notChecked) {
                LuunaObservedNote(name: "Run events", observation: follower.events, origin: origin)
            }
            if let events = follower.events.value {
                ForEach(events, id: \.sequence) { event in
                    Text(verbatim: "#\(event.sequence) \(event.fields["type"]?.stringValue ?? "event")")
                        .textRole(.caption, lineBox: false)
                    if let text = event.fields["payload"]?["chunk"]?.stringValue
                        ?? event.fields["payload"]?["text"]?.stringValue
                    {
                        Text(verbatim: String(text.prefix(2_000)))
                            .textRole(.bodySmall, lineBox: false)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }
}

/// Choose a project and ask for a draft of where you left off from this conversation. The draft opens for
/// review; nothing is saved until it is accepted.
struct RestartDraftControl: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var assistant: AssistantSession
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var restarts: RestartRecords
    @StateObject private var flow = RestartDraftFlow()
    @State private var slug = ""

    var body: some View {
        AssistantDetailsSection("Where you left off") {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(
                    "Draft what this conversation decided and the next exact action for a project. Nothing is saved "
                        + "until you accept it."
                )
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                if hubs.isEmpty {
                    Text(noHubsReason)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("Project", selection: $slug) {
                        Text("Choose a project").tag("")
                        ForEach(hubs) { hub in Text(verbatim: hub.title).tag(hub.slug) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Project")
                }
                HStack(spacing: Space.s2) {
                    Button("Draft where you left off") { flow.start(project: slug, assistant: assistant) }
                        .buttonStyle(.secondary)
                        .disabled(slug.isEmpty || assistant.isStreaming || flow.isDrafting)
                    if flow.isDrafting { StreamingDots(label: "Drafting") }
                }
                if let failure = flow.failure {
                    ReasonNote(failure, tone: .danger, next: "Try again, or ask about the project first.")
                }
            }
        }
        .restartReview(flow, restarts: restarts)
    }

    private var hubs: [ProjectHub] { projects.hubs?.value ?? [] }

    private var noHubsReason: String {
        guard model.vaultSession.vault != nil else { return "Choose a vault to list its projects." }
        guard let hubs = projects.hubs else { return "Projects have not been read yet." }
        if let reason = WorkspaceAssistantContext.unreadableReason(hubs) { return "The project list \(reason)." }
        return "No projects were found in 01-projects."
    }
}
