import DailyCore
import SwiftUI

/// Projects: a list of project names beside the selected project's detail. The project notes in `01-projects`
/// keep their purpose and context; a bound Luuna project shows its native work read-only. The app changes only
/// its own associations.json when a checkout or a Luuna project is linked or unlinked.
///
/// The window title is the selected project, so the detail repeats no title. When the window is too narrow for
/// both columns, the list folds away while a project is shown and a toolbar toggle brings it back
/// (`ProjectsLayout`).
struct ProjectsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var vaultSession: VaultSession
    @State private var query = ""
    @State private var width: CGFloat = 0
    @State private var listRequested = false

    private var layout: ProjectsLayout {
        ProjectsLayout(width: width, hasSelection: projects.detail != nil, listRequested: listRequested)
    }

    var body: some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .screenTitle(projects.detail?.hub.title ?? AppSection.projects.title)
            .screenToolbar { toolbarItems }
            .task {
                if projects.hubs == nil { await projects.refresh() }
            }
    }

    @ViewBuilder private var toolbarItems: some View {
        if layout.offersListToggle {
            Toggle(isOn: $listRequested) {
                Label("Project list", systemImage: "list.bullet")
            }
            .help("Show or hide the project list")
        }
        if let hub = projects.detail?.hub {
            Button {
                model.openNote(hub.path)
            } label: {
                Label("Open in Notes", systemImage: "doc.text")
            }
            .help("Open \(hub.path) in Notes")
        }
        if vaultSession.vault != nil {
            Button {
                Task { await projects.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(projects.isRefreshing)
            .help("Read the projects in 01-projects again")
        }
    }

    @ViewBuilder private var content: some View {
        if vaultSession.vault == nil {
            Page(width: .fill) {
                EmptyState(
                    "No vault chosen",
                    description:
                        "Projects are read from the 01-projects folder of your vault. Choose the vault to see them.",
                    systemImage: AppSection.projects.symbol
                ) {
                    Button(AppCommand.chooseVault.title) { model.chooseVault() }.buttonStyle(.primary)
                }
            }
        } else if let hubs = projects.hubs, hubs.value.isEmpty {
            Page(width: .fill) { Self.emptyState(hubs) }
        } else if projects.hubs == nil {
            Page(width: .fill) { EmptyState("Reading projects…", systemImage: AppSection.projects.symbol) }
        } else {
            split
        }
    }

    /// No project note was found, or the folder could not be read: never shown as "nothing to do".
    @ViewBuilder static func emptyState(_ hubs: SourceObservation<[ProjectHub]>) -> some View {
        if hubs.state.isReadable {
            EmptyState(
                "No projects",
                description: "No Markdown file in 01-projects has type: project in its frontmatter.",
                systemImage: AppSection.projects.symbol)
        } else {
            let status = ProjectList.status(of: hubs)
            EmptyState(
                "Projects could not be read", description: status.text, systemImage: AppSection.projects.symbol,
                tone: status.tone)
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            if layout.showsList {
                ProjectList(query: $query)
                    .frame(width: ProjectsLayout.listWidth)
                Divider()
            }
            Page(width: .fill) { ProjectDetailCard() }
                .id(projects.selectedSlug)
                .frame(minWidth: 0, maxWidth: .infinity)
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

/// The list column: a filter field, the native list of project names with when each was last updated (each note's
/// path is the tooltip and the accessibility value), and the 01-projects read state at its foot.
struct ProjectList: View {
    @Binding var query: String
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var projects: ProjectsStore

    var body: some View {
        VStack(spacing: 0) {
            SearchField("Filter projects", text: $query)
                .padding(.horizontal, Space.s3)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s1)
            if shown.isEmpty {
                EmptyState("No project matches “\(query)”")
                    .padding(.horizontal, Space.s3)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                list
            }
            if let hubs = projects.hubs {
                Divider()
                ObservedSourceLine(status: Self.status(of: hubs))
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var list: some View {
        List(selection: selection) {
            ForEach(shown) { hub in
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    Text(verbatim: hub.title)
                        .lineLimit(2)
                    if let updated = Self.updated(hub) {
                        Text(updated)
                            .textRole(.caption, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, Space.sHalf)
                .accessibilityElement(children: .combine)
                .tag(hub.slug)
                .help(hub.path)
                .accessibilityValue(Text(verbatim: hub.path))
                .contextMenu { menu(hub) }
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("Projects")
    }

    @ViewBuilder private func menu(_ hub: ProjectHub) -> some View {
        Button("Open in Notes") { model.openNote(hub.path) }
        if let root = projects.vaultRoot {
            Button("Show in Finder") { _ = PathActions.reveal(root.appendingPathComponent(hub.path)) }
        }
        Button("Copy path") { PathActions.copy(hub.path) }
    }

    private var selection: Binding<String?> {
        Binding(get: { projects.selectedSlug }, set: { projects.select($0) })
    }

    /// When the project's newest note (or, without notes, its project note) was last saved, as a quiet second line
    /// ("Updated yesterday"), so the active projects stand out while scanning the list. A file date, never a status.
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

    private var shown: [ProjectHub] {
        let hubs = projects.hubs?.value ?? []
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return hubs }
        return hubs.filter { hub in
            [hub.title, hub.slug, hub.folder, hub.projectKey].contains { $0.localizedCaseInsensitiveContains(text) }
                || hub.tags.contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }
}
