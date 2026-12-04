import AppKit
import DailyCore
import SwiftUI

/// Open Loops: local tasks, Reminders and opted-in Mail, with native statuses and source states.
///
/// A source strip says what each source is (read, not allowed, off, capped) with its one fix. Then one list
/// (`OpenLoopsList`): what needs you (open local tasks, reminders and flagged mail), unread mail folded by subject,
/// and done items when the filter shows them. Filters and actions are in the toolbar; actions for a source that is not
/// connected are hidden, and its fix is offered in the strip instead.
struct OpenLoopsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var loops: OpenLoopsStore
    @EnvironmentObject private var tasks: TaskStore
    @EnvironmentObject private var reminders: RemindersService
    @State private var filter: OpenLoopsFilter
    @State private var composer: LoopComposer.Owner?
    @State private var selection: String?
    @State private var showsUnreadMail = true
    @State private var expandedGroups: Set<String>
    @State private var editing: TaskItem?
    @State private var deleting: TaskItem?
    /// A reminder Space asked to complete, waiting for the person to confirm.
    @State private var completing: OpenLoop?

    /// The screen as it first appears. The defaults are what the app shows; the others are for review renders.
    init(
        filter: OpenLoopsFilter = OpenLoopsFilter(), composer: LoopComposer.Owner? = nil,
        expandedGroups: Set<String> = []
    ) {
        _filter = State(initialValue: filter)
        _composer = State(initialValue: composer)
        _expandedGroups = State(initialValue: expandedGroups)
    }

    var body: some View {
        let sections = OpenLoopsSections(filter.apply(to: loops.loops))
        Page(scrolls: false) {
            if let composer {
                LoopComposer(owner: composer) { self.composer = nil }
            }
            OpenLoopsSourceStrip(summaries: summaries, perform: perform)
            feedback
            if let summary = filter.summary { filterLine(summary) }
            if sections.isEmpty {
                emptyList
            } else {
                OpenLoopsList(
                    sections: sections, today: model.today, mailCapped: mailCapped, nothingNeedsYou: nothingNeedsYou,
                    actions: rowActions, lookUp: { id in loops.loops.first { $0.id == id } },
                    selection: $selection, showsUnreadMail: $showsUnreadMail, expandedGroups: $expandedGroups
                )
                .confirmationDialog(
                    "Complete “\(completing?.title ?? "")” in Apple Reminders?",
                    isPresented: Binding(get: { completing != nil }, set: { if !$0 { completing = nil } })
                ) {
                    Button("Complete in Reminders") {
                        if let completing { toggle(completing) }
                    }
                } message: {
                    Text("It leaves this list. To undo, reopen it in the Reminders app.")
                }
            }
        }
        .screenTitle(AppSection.openLoops.title, subtitle: subtitle)
        .screenToolbar { toolbarActions }
        .sheet(item: $editing) { TaskEditSheet(task: $0) }
        .confirmationDialog(
            "Delete “\(deleting?.title ?? "")” from tasks.json?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let deleting { tasks.delete(deleting) }
            }
        } message: {
            Text("You can undo right after.")
        }
        .task {
            if loops.observations[.reminders] == nil { await loops.refresh() }
        }
    }

    // MARK: Toolbar

    @ViewBuilder private var toolbarActions: some View {
        Menu {
            Picker("Source", selection: $filter.source) {
                ForEach(LoopSourceFilter.offered, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            let projects = OpenLoopsFilter.projects(in: loops.loops)
            if !projects.isEmpty {
                Picker("Project", selection: $filter.project) {
                    Text("All projects").tag(String?.none)
                    ForEach(projects, id: \.self) { Text(verbatim: "project:\($0)").tag(String?.some($0)) }
                }
            }
            Toggle("Show done", isOn: $filter.showDone)
            if !filter.isDefault {
                Divider()
                Button("Clear filter") { filter = OpenLoopsFilter() }
            }
        } label: {
            Label(
                "Filter",
                systemImage: filter.isDefault
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .help("Filter by source, project or done items")
        Button {
            Task { await loops.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(loops.isRefreshing)
        .help("Refresh Reminders and Mail when opted in")
        // One add action. Reminders that are not allowed offer their fix in the source strip, not an add that
        // cannot work, so New reminder is in the menu only once Reminders is allowed.
        if reminders.status == .authorized {
            Menu {
                Button("New task") { composer = .task }
                Button("New reminder") { composer = .reminder }
            } label: {
                Label("New", systemImage: "plus")
            } primaryAction: {
                composer = .task
            }
            .help("New local task in tasks.json; choose New reminder from the menu to add to Apple Reminders")
        } else {
            Button {
                composer = .task
            } label: {
                Label("New task", systemImage: "plus")
            }
            .help("New local task in tasks.json")
        }
    }

    /// Today's dated work, from the owners' own dates: "2 due today, 1 overdue".
    private var subtitle: String? {
        let counts = loops.counts
        let parts = [
            counts.dueToday > 0 ? "\(counts.dueToday) due today" : nil,
            counts.overdue > 0 ? "\(counts.overdue) overdue" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: Sources

    private var summaries: [LoopSourceSummary] {
        OpenLoopsStore.authorities.map { authority in
            LoopSourceSummary(
                authority, observation: loops.observations[authority], reminders: reminders.status,
                mailEnabled: loops.mailEnabled, isRefreshing: loops.isRefreshing)
        }
    }

    private func perform(_ fix: LoopSourceSummary.Fix) {
        switch fix {
        case .allowReminders:
            Task {
                await reminders.requestAccess()
                await loops.refresh()
            }
        case .openRemindersPrivacy:
            SystemSettingsPane.reminders.open()
        case .openMailSettings:
            navigation.showSettings(tab: .permissions)
        case .openAutomationPrivacy:
            SystemSettingsPane.automation.open()
        }
    }

    /// Whether Mail's counts here are lower bounds (the read stopped at its cap) and the filter shows Mail.
    private var mailCapped: Bool {
        (filter.source == .all || filter.source == .mail) && MailOpenLoopReader.isCapped(loops.observations[.mail])
    }

    /// The sources whose latest read is missing or failed, so their items are unknown rather than none.
    private var unreadSources: [LoopAuthority] {
        OpenLoopsStore.authorities.filter { loops.observations[$0]?.state.isReadable != true }
    }

    private var nothingNeedsYou: String {
        unreadSources.isEmpty ? "Nothing needs you." : "Nothing open in the sources that were read."
    }

    // MARK: Feedback from the app's own stores

    @ViewBuilder private var feedback: some View {
        if let message = tasks.message { Callout(message, tone: .danger) }
        if let error = reminders.error { Callout(error, tone: .danger) }
        if let deleted = tasks.recentlyDeleted {
            Callout {
                HStack(spacing: Space.s3) {
                    Text("Deleted “\(deleted.title)” from tasks.json")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") { tasks.undoDelete() }.buttonStyle(.secondary)
                    Button("Dismiss") { tasks.dismissUndo() }.buttonStyle(.quiet)
                }
                .controlSize(.small)
            }
        }
    }

    private func filterLine(_ summary: String) -> some View {
        HStack(spacing: Space.s2) {
            Label("Showing \(summary)", systemImage: "line.3.horizontal.decrease.circle.fill")
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            Button("Clear filter") { filter = OpenLoopsFilter() }
                .buttonStyle(.quiet)
                .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Empty

    @ViewBuilder private var emptyList: some View {
        if filter.source == .reminders, reminders.status != .authorized {
            RemindersAccessState()
        } else if let authority = filter.source.authority, loops.observations[authority]?.state.isReadable != true {
            let summary = summaries.first { $0.authority == authority }
            EmptyState(
                "\(LoopSourceSummary.name(of: authority)): \(summary?.state ?? "not read")",
                description: summary?.detail, systemImage: AppSection.openLoops.symbol, tone: summary?.tone
            ) {
                if let fix = summary?.fix {
                    Button(fix.title) { perform(fix) }.buttonStyle(.secondary)
                }
            }
        } else {
            EmptyState(
                (filter.showDone ? "No items" : "Nothing open") + (filter.project.map { " for project:\($0)" } ?? ""),
                description: unreadSources.isEmpty || filter.source != .all
                    ? nil
                    : "\(unreadSources.map(LoopSourceSummary.name(of:)).formatted(.list(type: .and))) were not read, "
                        + "so their items are not counted here.",
                systemImage: AppSection.openLoops.symbol)
        }
    }

    // MARK: Row actions

    private var rowActions: OpenLoopRowActions {
        OpenLoopRowActions(
            toggle: { toggle($0) }, confirmCompleteReminder: { completing = $0 },
            edit: { editing = loops.task(for: $0) }, delete: { deleting = loops.task(for: $0) },
            openNote: { model.openNote($0) })
    }

    /// Complete or reopen a local task; complete a reminder in Apple Reminders. Nothing else accepts it.
    private func toggle(_ loop: OpenLoop) {
        let actions = loop.ownerActions
        if actions.contains(.complete) || actions.contains(.reopen) {
            if let task = loops.task(for: loop) { tasks.toggle(task) }
        } else if actions.contains(.completeReminder), let item = loops.reminder(for: loop) {
            Task { await reminders.complete(item) }
        }
    }
}
