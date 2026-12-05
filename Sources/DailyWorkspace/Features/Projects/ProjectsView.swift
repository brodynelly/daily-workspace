import DailyCore
import SwiftUI

/// The Projects detail's four views of a Luuna project, each read-only from the runtime.
enum ProjectTab: String, CaseIterable, Identifiable {
    case board, expertise, prompts, roots

    var id: String { rawValue }

    var title: String {
        switch self {
        case .board: return "Board"
        case .expertise: return "Expertise"
        case .prompts: return "Prompts"
        case .roots: return "Roots"
        }
    }

    var help: String {
        switch self {
        case .board: return "Tickets by workflow state (Missions)"
        case .expertise: return "The project's memory as a graph (Atlas)"
        case .prompts: return "Versioned prompts (Beacon)"
        case .roots: return "Accepted intent and pending proposals"
        }
    }
}

/// Projects: the Luuna runtime's projects (`lu projects --json`) beside the selected project's Board, Expertise,
/// Prompts and Roots, all read-only. A project's vault hub, where you left off, repositories and runtime facts are
/// in the window inspector's Notes & context (toolbar toggle), shown when an association links a hub. The app
/// changes only its own associations.json, when a project note is linked or unlinked.
///
/// The window title is the selected project. When the window is too narrow for both columns, the list folds away
/// while a project is shown and a toolbar toggle brings it back (`ProjectsLayout`).
struct ProjectsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var luunaWork: LuunaWorkStore
    @EnvironmentObject private var knowledge: LuunaKnowledgeStore
    @State private var query = ""
    @State private var width: CGFloat = 0
    @State private var listRequested = false
    /// The hub a confirmed "Snapshot to vault" writes under, while its confirmation is shown.
    @State private var snapshotHub: String?
    @State private var snapshotMessage: String?

    private var hasSelection: Bool { projects.selectedLuuna != nil || projects.detail != nil }

    private var layout: ProjectsLayout {
        ProjectsLayout(width: width, hasSelection: hasSelection, listRequested: listRequested)
    }

    var body: some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .screenTitle(title)
            .screenToolbar { toolbarItems }
            .confirmationDialog(
                "Propose Luuna snapshots for review?",
                isPresented: Binding(get: { snapshotHub != nil }, set: { if !$0 { snapshotHub = nil } })
            ) {
                Button("Propose for review") { if let snapshotHub { snapshot(hubPath: snapshotHub) } }
            } message: {
                Text(snapshotHub.map(Self.snapshotDescription) ?? "")
            }
            .alert(
                "Snapshot to vault",
                isPresented: Binding(get: { snapshotMessage != nil }, set: { if !$0 { snapshotMessage = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(snapshotMessage ?? "")
            }
            .task {
                if projects.hubs == nil { await projects.refresh() }
                if luuna.projects.value == nil, !luuna.isRefreshing { await luuna.refresh() }
            }
    }

    private var title: String {
        if let binding = projects.selectedLuuna {
            return luuna.projects.value?.first { $0.id == binding.projectID }?.name ?? binding.projectID
        }
        return projects.detail?.hub.title ?? AppSection.projects.title
    }

    @ViewBuilder private var toolbarItems: some View {
        if layout.offersListToggle {
            Toggle(isOn: $listRequested) {
                Label("Project list", systemImage: "list.bullet")
            }
            .help("Show or hide the project list")
        }
        if hasSelection {
            Toggle(isOn: navigation.inspectorToggle(.projectContext)) {
                Label("Notes & context", systemImage: "sidebar.trailing")
            }
            .help("Show the project note, where you left off, repositories and runtime facts")
        }
        if projects.selectedLuuna != nil {
            Button {
                startSnapshot()
            } label: {
                Label("Snapshot to vault", systemImage: "square.and.arrow.down.on.square")
            }
            .help("Propose the board, expertise, prompts and roots as notes in the project's luuna folder, for review")
        }
        Button {
            refresh()
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(luuna.isRefreshing || luunaWork.isRefreshing || knowledge.isRefreshing)
        .help("Read the projects and the selected project from Luuna again")
    }

    private func startSnapshot() {
        guard let binding = projects.selectedLuuna else { return }
        switch LuunaVaultSnapshot.hubPath(for: binding, associations: projects.associations) {
        case .success(let hub): snapshotHub = hub
        case .failure(let refusal): snapshotMessage = refusal.message
        }
    }

    private func snapshot(hubPath: String) {
        guard let binding = projects.selectedLuuna else { return }
        let target = LuunaVaultSnapshot.Target(binding: binding, name: title, hubPath: hubPath)
        snapshotMessage =
            LuunaVaultSnapshot.propose(
                target, work: luunaWork, knowledge: knowledge, changes: model.vaultChanges
            ).summary
    }

    static func snapshotDescription(hubPath: String) -> String {
        let folder =
            LuunaSnapshotMarkdown.path(for: .board, hubPath: hubPath)
            .map { ($0 as NSString).deletingLastPathComponent } ?? hubPath
        return "Board, Expertise, Prompts and Roots, as last read from Luuna, become board.md, expertise.md, "
            + "prompts.md and roots.md in \(folder)/. Each waits in the Assistant’s Changes until you apply it."
    }

    private func refresh() {
        Task { await luuna.refresh() }
        Task { await luunaWork.refresh() }
        Task { await knowledge.refresh() }
        Task { await projects.refresh() }
    }

    @ViewBuilder private var content: some View {
        if let records = luuna.projects.value, !records.isEmpty || hasSelection {
            split
        } else if luuna.projects.value != nil, luuna.projects.state.isSuccess {
            // Only a current, successful read may say there are none; a retained empty list after a failed read
            // shows the failure below.
            Page(width: .fill) {
                EmptyState(
                    "No Luuna projects",
                    description: "The runtime at \(luuna.origin) has no registered project. Register one with lu.",
                    systemImage: AppSection.projects.symbol)
            }
        } else if projects.detail != nil {
            // A project note opened from elsewhere (Feed) while Luuna is not connected.
            split
        } else {
            Page(width: .fill) { notConnected }
        }
    }

    /// The runtime could not be read: never shown as "no projects".
    @ViewBuilder private var notConnected: some View {
        let status = LuunaStatusWords.connection(luuna)
        if luuna.connectionState == .unavailable(.notChecked) && luuna.hasToken {
            EmptyState("Reading Luuna projects…", systemImage: AppSection.projects.symbol)
        } else {
            EmptyState(
                "Luuna projects could not be read", description: status.text,
                systemImage: AppSection.projects.symbol, tone: status.tone
            ) {
                Button("Luuna settings…") { navigation.showSettings(tab: .luuna) }
                    .buttonStyle(.secondary)
            }
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            if layout.showsList {
                LuunaProjectList(query: $query)
                    .frame(width: ProjectsLayout.listWidth)
                Divider()
            }
            LuunaProjectDetail()
                .id(projects.selectedLuuna)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Whether the project list shows beside the detail. Both fit from `listWidth + detailMinWidth` of room. Below
/// that, the list shows only while nothing is selected or the person asked for it with the toolbar toggle, so
/// the detail keeps the whole width at 860 and 760 pt windows.
struct ProjectsLayout: Equatable {
    static let listWidth: CGFloat = Metrics.sidebarWidth
    static let detailMinWidth: CGFloat = 440

    /// The screen's width; 0 before the first layout (treated as roomy).
    let width: CGFloat
    let hasSelection: Bool
    /// The toolbar's Project list toggle.
    let listRequested: Bool

    var listFits: Bool { width <= 0 || width >= Self.listWidth + 1 + Self.detailMinWidth }
    var showsList: Bool { listFits || !hasSelection || listRequested }
    /// The toolbar offers the list toggle only while the list can fold away.
    var offersListToggle: Bool { !listFits && hasSelection }
}

/// The list column: a filter field, the runtime's projects as colourful cards by name (the id in the tooltip and
/// accessibility value, and below the name when it differs), and the connection's state at its foot.
struct LuunaProjectList: View {
    @Binding var query: String
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        VStack(spacing: 0) {
            SearchField("Filter projects", text: $query)
                .padding(.horizontal, Space.s3)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s1)
            if shown.isEmpty, !query.isEmpty {
                EmptyState("No project matches “\(query)”")
                    .padding(.horizontal, Space.s3)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                list
            }
            Divider()
            ObservedSourceLine(status: LuunaStatusWords.connection(luuna))
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The projects as Playroom cards, each on its own wash (the same colour as on Today), the selected one lifted
    /// with the accent outline. Up and Down move the selection while the list has focus.
    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.s2) {
                    ForEach(shown) { record in
                        LuunaProjectCard(
                            record: record,
                            secondLine: Self.secondLine(record, hub: projects.hub(for: binding(record))?.title),
                            selected: projects.selectedLuuna == binding(record)
                        ) {
                            projects.selectLuuna(binding(record))
                        }
                    }
                }
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
            }
            // Keep the selected card on screen when Up or Down moves the selection past the visible cards.
            .onChange(of: projects.selectedLuuna) { _, selected in
                if let selected { proxy.scrollTo(selected.projectID) }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand(perform: move)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Luuna projects")
    }

    private func move(_ direction: MoveCommandDirection) {
        let ids = shown.map(binding)
        let index = projects.selectedLuuna.flatMap { ids.firstIndex(of: $0) }
        switch direction {
        case .up: if let index, index > 0 { projects.selectLuuna(ids[index - 1]) }
        case .down:
            let next = index.map { $0 + 1 } ?? 0
            if next < ids.count { projects.selectLuuna(ids[next]) }
        default: break
        }
    }

    private func binding(_ record: LuunaProjectRecord) -> LuunaProjectBinding {
        LuunaProjectBinding(origin: luuna.origin, projectID: record.id)
    }

    /// The id when the name hides it, then the linked project note, if any ("dw · Notes: Daily Workspace").
    static func secondLine(_ record: LuunaProjectRecord, hub: String?) -> String? {
        var parts: [String] = []
        if record.name.caseInsensitiveCompare(record.id) != .orderedSame { parts.append(record.id) }
        if let hub { parts.append("Notes: \(hub)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var shown: [LuunaProjectRecord] {
        let records = (luuna.projects.value ?? []).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return records }
        return records.filter {
            $0.name.localizedCaseInsensitiveContains(text) || $0.id.localizedCaseInsensitiveContains(text)
        }
    }
}

/// Helpers kept for the project hubs read from 01-projects (Notes & context, the Assistant, Feed).
enum ProjectList {
    /// When the project's newest note (or, without notes, its project note) was last saved, as a quiet line
    /// ("Updated yesterday"). A file date, never a status.
    static func updated(_ hub: ProjectHub, now: Date = Date()) -> String? {
        updated(modified: hub.latestNoteModified ?? hub.modified, now: now)
    }

    /// "Updated today", "Updated yesterday", "Updated 3 weeks ago"; nil without a date.
    static func updated(modified: Date?, now: Date) -> String? {
        guard let date = modified else { return nil }
        if Calendar.current.isDate(date, inSameDayAs: now) { return "Updated today" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        let words = formatter.localizedString(for: date, relativeTo: now)
        return "Updated \(words)"
    }

    static func status(of hubs: SourceObservation<[ProjectHub]>) -> ObservedSource {
        let count = hubs.value.count
        return ObservedSource("01-projects", observation: hubs, summary: count == 1 ? "1 project" : "\(count) projects")
    }
}

/// The selected Luuna project: Playroom pill tabs over Board, Expertise, Prompts and Roots. A project note
/// selected without a Luuna project (from Feed) shows its Notes & context instead.
struct LuunaProjectDetail: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        if let binding = projects.selectedLuuna {
            VStack(spacing: 0) {
                PillTabs(
                    options: ProjectTab.allCases, selection: $navigation.projectTab, title: \.title, help: \.help
                )
                .accessibilityLabel("View")
                .padding(.horizontal, Space.s4)
                .padding(.vertical, Space.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if binding.origin != luuna.origin {
                    Page(width: .fill) {
                        ReasonNote(
                            "This project belongs to \(binding.origin), not \(luuna.origin), so nothing is read.",
                            tone: .attention)
                    }
                } else {
                    tab.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else if projects.detail != nil {
            Page(width: .fill) {
                ReasonNote(
                    "This project note is not linked to a Luuna project. Link it from the project's Notes & context.",
                    tone: .neutral)
                ProjectDetailCard()
            }
        } else {
            Page(width: .fill) {
                EmptyState(
                    "No project selected",
                    description: "Choose a project in the list to see its board, expertise, prompts and roots.",
                    systemImage: AppSection.projects.symbol)
            }
        }
    }

    @ViewBuilder private var tab: some View {
        switch navigation.projectTab {
        case .board: LuunaBoardView()
        case .expertise: ExpertiseView()
        case .prompts: PromptsView()
        case .roots: RootsView()
        }
    }
}
