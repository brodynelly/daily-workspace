import AppKit
import DailyCore
import SwiftUI

/// One loop list screen (`AppSection.loopAuthorities`): Open Loops lists local tasks only, Mail lists opted-in
/// Apple Mail and Reminders lists Apple Reminders, each with native statuses and its source state.
///
/// A source strip says what the source is (read, not allowed, off, capped) with its one fix. Then one list
/// (`OpenLoopsList`): what needs you, unread mail folded by subject, and done items when the filter shows them.
/// Filters and actions are in the toolbar; actions for a source that is not connected are hidden, and its fix is
/// offered in the strip instead. On Open Loops the inspector shows what is related to the selected task.
struct OpenLoopsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var loops: OpenLoopsStore
    @EnvironmentObject private var tasks: TaskStore
    @EnvironmentObject private var reminders: RemindersService
    @EnvironmentObject private var gmail: GmailAccount
    @EnvironmentObject private var snoozes: MailSnoozeStore
    @State private var filter: OpenLoopsFilter
    @State private var composer: LoopComposer.Owner?
    @State private var selection: String?
    @State private var showsUnreadMail = true
    @State private var expandedGroups: Set<String>
    @State private var editing: TaskItem?
    @State private var deleting: TaskItem?
    /// A reminder Space asked to complete, waiting for the person to confirm.
    @State private var completing: OpenLoop?
    /// What the last Mail action did, once Mail answered.
    @State private var mailResult: (text: String, failed: Bool)?
    @State private var snoozing: OpenLoop?
    /// The screen this list is: Open Loops, Mail or Reminders.
    let screen: AppSection

    /// The screen as it first appears. The defaults are what the app shows; the others are for review renders.
    init(
        screen: AppSection = .openLoops, filter: OpenLoopsFilter = OpenLoopsFilter(),
        composer: LoopComposer.Owner? = nil, expandedGroups: Set<String> = []
    ) {
        self.screen = screen
        _filter = State(initialValue: filter)
        _composer = State(initialValue: composer)
        _expandedGroups = State(initialValue: expandedGroups)
    }

    /// The sources this screen lists.
    private var authorities: [LoopAuthority] { screen.loopAuthorities ?? [.local] }

    /// The loops of this screen's sources, in the store's order.
    private var shown: [OpenLoop] {
        loops.loops.filter { loop in
            // Mail hides snoozed messages, except in the Snoozed split, which shows only them.
            authorities.contains(loop.authority)
                && (screen != .mail || snoozes.hides(loop) == (filter.mailSplit == .snoozed))
        }
    }

    var body: some View {
        let sections = OpenLoopsSections(filter.apply(to: shown))
        Page(width: .reading, scrolls: false) {
            if let composer {
                LoopComposer(owner: composer) { self.composer = nil }
            }
            // A one-source screen with nothing listed explains its source and fix in the empty state; the strip
            // would repeat both.
            if !(sections.isEmpty && authorities.count == 1) {
                OpenLoopsSourceStrip(summaries: summaries, perform: perform)
            }
            feedback
            if screen == .mail { mailTriageBar }
            if let summary = filter.summary { filterLine(summary) }
            if sections.isEmpty {
                emptyList
            } else {
                OpenLoopsList(
                    sections: sections, today: model.today, mailCapped: mailCapped, nothingNeedsYou: nothingNeedsYou,
                    actions: rowActions, lookUp: { id in loops.loops.first { $0.id == id } },
                    selection: $selection, showsUnreadMail: $showsUnreadMail, expandedGroups: $expandedGroups
                )
                .cardContainer(fill: Theme.surfaceRaised)
                .padding(.top, Space.s2)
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
        .mailSnoozeDialog($snoozing, store: snoozes) { mailResult = ($0, snoozes.problem != nil) }
        .screenTitle(screen.title, subtitle: subtitle)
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
        .onAppear { if screen == .openLoops, selection == nil { selection = navigation.relatedLoop } }
        .onChange(of: selection) { _, id in
            if screen == .openLoops { navigation.relatedLoop = id }
        }
    }

    // MARK: Toolbar

    @ViewBuilder private var toolbarActions: some View {
        Menu {
            let projects = OpenLoopsFilter.projects(in: shown)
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
        .help("Filter by project or done items")
        if screen == .openLoops {
            Toggle(isOn: inspectorShown) {
                Label("Related", systemImage: "sidebar.right")
            }
            .help("Show notes, Luuna tickets and events that share words with the selected task")
        }
        Button {
            Task { await loops.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(loops.isRefreshing)
        .help(screen == .mail ? "Read Mail again when opted in" : "Refresh tasks and Reminders")
        // One add action per screen. Reminders that are not allowed offer their fix in the source strip, not an
        // add that cannot work. Mail has no add.
        if screen == .openLoops {
            Button {
                composer = .task
            } label: {
                Label("New task", systemImage: "plus")
            }
            .help("New local task in tasks.json")
        } else if screen == .reminders, reminders.status == .authorized {
            Button {
                composer = .reminder
            } label: {
                Label("New reminder", systemImage: "plus")
            }
            .help("New reminder in Apple Reminders")
        }
    }

    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { navigation.screenInspector == .loopContext },
            set: { navigation.screenInspector = $0 ? .loopContext : nil })
    }

    /// Today's dated work, from the owners' own dates: "2 due today, 1 overdue".
    private var subtitle: String? {
        guard screen != .mail else { return nil }
        let today = model.today
        let dueToday = loops.dueOn(today).filter { authorities.contains($0.authority) }.count
        let overdue = loops.overdue(before: today).filter { authorities.contains($0.authority) }.count
        let parts = [
            dueToday > 0 ? "\(dueToday) due today" : nil,
            overdue > 0 ? "\(overdue) overdue" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: Sources

    private var summaries: [LoopSourceSummary] {
        authorities.map { authority in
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
        authorities.contains(.mail) && MailOpenLoopReader.isCapped(loops.observations[.mail])
    }

    /// The sources whose latest read is missing or failed, so their items are unknown rather than none.
    private var unreadSources: [LoopAuthority] {
        authorities.filter { loops.observations[$0]?.state.isReadable != true }
    }

    /// Every Mail source's latest read finished with nothing missing: only then is an empty list inbox zero.
    private var everyMailSourceReadInFull: Bool {
        authorities.allSatisfy { authority in
            guard let state = loops.observations[authority]?.state else { return false }
            return state == .empty || state == .populated
        }
    }

    private var nothingNeedsYou: String {
        unreadSources.isEmpty ? "Nothing needs you." : "Nothing open in the sources that were read."
    }

    static func unreadableEmptyTitle(unreadSourceCount: Int, sourceCount: Int) -> String {
        unreadSourceCount == sourceCount ? "Sources not read" : "No items from sources that were read"
    }
}

// MARK: Feedback from the app's own stores

extension OpenLoopsView {

    @ViewBuilder private var feedback: some View {
        if let mailResult {
            Callout(tone: mailResult.failed ? .danger : .success) {
                HStack(spacing: Space.s3) {
                    Text(mailResult.text).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Dismiss") { self.mailResult = nil }.buttonStyle(.quiet)
                }
                .controlSize(.small)
            }
        }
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

    private var mailTriageBar: some View {
        guard everyMailSourceReadInFull else {
            return MailTriageBar(filter: $filter, counts: [:])
        }
        var unsplit = filter
        unsplit.mailSplit = .all
        let mail = loops.loops.filter { authorities.contains($0.authority) }
        var counts = MailTriageBar.counts(of: unsplit.apply(to: mail.filter { !snoozes.hides($0) }))
        counts[.snoozed] = unsplit.apply(to: mail.filter(snoozes.hides)).count
        return MailTriageBar(filter: $filter, counts: counts)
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
        if screen == .reminders, reminders.status != .authorized {
            RemindersAccessState()
        } else if let authority = authorities.first, authorities.count == 1,
            loops.observations[authority]?.state.isReadable != true
        {
            let summary = summaries.first { $0.authority == authority }
            EmptyState(
                "\(LoopSourceSummary.name(of: authority)): \(summary?.state ?? "not read")",
                description: summary?.detail, systemImage: screen.symbol, tone: summary?.tone
            ) {
                if let fix = summary?.fix {
                    Button(fix.title) { perform(fix) }.buttonStyle(.secondary)
                }
            }
        } else if !unreadSources.isEmpty {
            EmptyState(
                Self.unreadableEmptyTitle(unreadSourceCount: unreadSources.count, sourceCount: authorities.count),
                description: "Check the source states above for what is available.", systemImage: screen.symbol,
                tone: .attention)
        } else if screen == .mail, everyMailSourceReadInFull, filter.isDefault, filter.query.isEmpty,
            filter.mailSplit == .all
        {
            // Inbox zero only when every Mail source was read: an unread source is unknown, never empty.
            EmptyState(
                "Inbox zero", description: "Every unread and flagged message is handled.", systemImage: "sun.max",
                tone: .success)
        } else {
            EmptyState(
                (filter.showDone ? "No items" : "Nothing open") + (filter.project.map { " for project:\($0)" } ?? ""),
                description: nil, systemImage: screen.symbol)
        }
    }

    // MARK: Row actions

    private var rowActions: OpenLoopRowActions {
        OpenLoopRowActions(
            toggle: { toggle($0) }, confirmCompleteReminder: { completing = $0 },
            edit: { editing = loops.task(for: $0) }, delete: { deleting = loops.task(for: $0) },
            openNote: { model.openNote($0) }, mail: { runMail($0, on: $1) }, snooze: { snoozing = $0 })
    }

    /// Runs one Mail action, says what Mail did, and reads Mail again after a change so the list shows Mail's state.
    private func runMail(_ action: MailMessageAction, on loop: OpenLoop) {
        guard let id = MailMessageAction.messageID(of: loop) else { return }
        guard loop.authority == .gmail || loops.mailEnabled else { return }
        Task {
            let failure =
                loop.authority == .gmail
                ? await gmail.perform(action, messageID: id)
                : await MailMessageRunner.perform(action, messageID: id)
            mailResult = (failure ?? action.doneWords, failure != nil)
            if failure == nil, action != .open, action != .reply { await loops.refresh() }
        }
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
