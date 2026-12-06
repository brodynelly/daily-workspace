import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// Which sources a snapshot state starts with. Everything is a fake: no EventKit, Keychain, network, Mail
/// automation, `lu` process or real vault is touched.
struct SnapshotOptions {
    var feedLoading = false
    var vault = true
    var calendarAuthorized = true
    /// Reminders stays "not allowed" by default, as the owner runs the app (decision 2026-11-15).
    var remindersAuthorized = false
    /// Opted-in Mail metadata rows `[message id, subject, status marker]`; nil leaves Mail off.
    var mailRows: [[String]]?
    var mailIncomplete = false
    var assistantConnected = false
    var luunaConnected = true
    var tasks = true
    /// Incomplete Apple reminders the fake store returns once Reminders is allowed (`SnapshotReminders`).
    var reminderEntries: [ReminderEntry] = []
    /// First-launch setup was finished, as on every install after its first launch. False with `vault: false`
    /// opens the setup sheet over the main window (`firstLaunchOnboarding`).
    var onboardingCompleted = true
}

/// An `AppModel` built from fakes over a disposable copy of the fixture vault, with helpers that put it into a
/// state before the window is drawn.
@MainActor
final class SnapshotWorkspace {
    let model: AppModel
    /// Never registers a global hot key: the snapshot settings unbind `globalCapture`.
    let shortcut = GlobalCaptureShortcut()
    let calendarStore = FakeCalendarStore()
    let today = LocalDay(Date())
    private let calendar = Calendar.current

    init(options: SnapshotOptions, testCase: XCTestCase) throws {
        let scratch = try makeTemporaryVault(testCase)
        let directory = WorkspaceDirectory(url: scratch.appendingPathComponent("app-folder", isDirectory: true))
        try directory.prepare()
        if !options.feedLoading { try SnapshotFeed.seed(in: directory) }
        let yesterday = LocalDay(calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        let vaultRoot = try SnapshotVault.make(in: scratch, today: today, yesterday: yesterday)

        calendarStore.authorization = options.calendarAuthorized ? .authorized : .notRequested
        calendarStore.calendars = [
            CalendarChoice(id: "work", title: "Work"), CalendarChoice(id: "home", title: "Home"),
        ]
        let reminders = FakeReminderStore()
        reminders.authorization = options.remindersAuthorized ? .authorized : .notRequested
        reminders.reminders = options.reminderEntries
        let luunaKeys = FakeKeyStore()
        if options.luunaConnected {
            luunaKeys.fake(LuunaSettings.account(for: .standard)).key = "snapshot-fixture-token"
        }
        let assistantKeys = FakeKeyStore()
        if options.assistantConnected { assistantKeys.key = "sk-ant-snapshot-fixture" }

        var dependencies = AppModel.Dependencies.test(
            directory: directory, reminderStore: reminders, luunaReader: SnapshotLuuna.reader(),
            luunaWorkReader: SnapshotLuuna.workReader(), luunaKnowledgeReader: SnapshotLuuna.knowledgeReader(),
            luunaKeys: luunaKeys, agentTransport: SnapshotConversation.transport(today: today),
            assistantKeys: assistantKeys, calendarStore: calendarStore
        ) {
            // Registering ⌘⇧Space from the test process could take the owner's capture shortcut.
            $0.shortcutOverrides["globalCapture"] = ShortcutOverride(nil)
            $0.assistantEnabled = options.assistantConnected
            if options.assistantConnected { $0.assistantProvider = .anthropic }
            $0.mailEnabled = options.mailRows != nil
            $0.onboardingCompleted = options.onboardingCompleted
        }
        dependencies.feedFetcher = options.feedLoading ? SnapshotLoadingFeed() : FakeFeedFetcher()
        dependencies.openRouterTransport = FakeAgentTransport()
        dependencies.openRouterKeyStore = FakeKeyStore()
        let mail = FakeMailResponseSource(.data(rows: options.mailRows ?? [], incomplete: options.mailIncomplete))
        dependencies.makeMail = { MailOpenLoopReader(enabled: $0, responseSource: mail) }
        model = AppModel(dependencies: dependencies)

        seedCalendar()
        if options.tasks { seedTasks() }
        if options.vault {
            try seedRestartRecord(directory: directory, vaultRoot: vaultRoot)
            model.useVault(at: vaultRoot)
        }
        waitForSources()
    }

    /// The main window's content, built as `DailyWorkspaceApp` builds it.
    var mainWindow: some View {
        RootView()
            .workspaceEnvironment(model)
            .environmentObject(shortcut)
            .frame(minWidth: 760, minHeight: 540)
    }

    /// The main window with first-launch setup open at `step`, presented as `firstLaunchOnboarding` presents it
    /// (which always starts at the welcome page). Choosing a vault is inert here: no `NSOpenPanel` opens.
    func onboardingWindow(at step: OnboardingFlow.Step) -> AnyView {
        let flow = OnboardingFlow(actions: .workspace(model, chooseVault: {}), step: step)
        return AnyView(
            mainWindow.sheet(isPresented: .constant(true)) {
                OnboardingSheet(flow: flow).workspaceEnvironment(self.model)
            })
    }

    // MARK: Steps

    func go(_ section: AppSection) { model.navigation.section = section }

    func selectProject(_ slug: String, bindLuuna: Bool = false) {
        model.projects.select(slug)
        if bindLuuna { _ = model.projects.bindLuuna(origin: model.luuna.origin, projectID: "daily-workspace") }
        RunLoopSpin.spin(for: 0.3)
    }

    /// Selects a Luuna project on the Projects screen at `tab`, and waits for its reads.
    func selectLuunaProject(_ id: String, tab: ProjectTab, linkHub: String? = nil) {
        go(.projects)
        model.projects.selectLuuna(LuunaProjectBinding(origin: model.luuna.origin, projectID: id))
        if let linkHub { _ = model.projects.linkHub(path: linkHub) }
        model.navigation.projectTab = tab
        RunLoopSpin.wait { await self.model.luunaWork.refresh() }
        RunLoopSpin.wait { await self.model.luunaKnowledge.refresh() }
        RunLoopSpin.spin(for: 0.3)
    }

    /// Asks through the fake transport and waits for the answer to be added to the transcript.
    func ask(_ question: String) {
        let count = model.assistant.turns.count
        model.assistant.send(question)
        RunLoopSpin.spin(
            until: { self.model.assistant.turns.count > count && !self.model.assistant.isStreaming }, timeout: 5)
    }

    func openNote(_ path: String) {
        model.openNote(path)
        RunLoopSpin.spin(for: 0.1)
    }

    // MARK: Seeds

    private func waitForSources() {
        RunLoopSpin.wait { await self.model.openLoops.refresh() }
        RunLoopSpin.wait { await self.model.projects.refresh() }
        RunLoopSpin.wait { await self.model.luunaWork.refreshGlobalHome() }
        RunLoopSpin.wait { await self.model.luuna.refresh() }
        RunLoopSpin.spin(for: 0.2)
    }

    private func seedTasks() {
        let offset = { (days: Int) in LocalDay(self.calendar.date(byAdding: .day, value: days, to: Date()) ?? Date()) }
        _ = model.tasks.add(title: "Send the overhaul snapshots for review", due: today)
        _ = model.tasks.add(title: "Book the plumber before the counters arrive", due: today)
        _ = model.tasks.add(title: "Renew the domain for the reading notes site", due: offset(-2))
        _ = model.tasks.add(title: "Order drip tubing and stakes", due: offset(3))
        _ = model.tasks.add(title: "Read chapter 4 of the winter book", due: nil)
    }

    private func seedCalendar() {
        let work = Color(nsColor: .systemBlue)
        let home = Color(nsColor: .systemOrange)
        var events: [Date: [AgendaEvent]] = [:]
        let week = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? calendar.startOfDay(for: Date())
        let todayStart = calendar.startOfDay(for: Date())
        let later = { (days: Int) in self.calendar.date(byAdding: .day, value: days, to: week) ?? week }
        let plan = [
            PlannedEvent(day: todayStart, hour: 9, minute: 30, length: 15, title: "Standup", onWork: true),
            PlannedEvent(
                day: todayStart, hour: 14, minute: 0, length: 60, title: "Design review: native toolbar",
                onWork: true),
            PlannedEvent(day: todayStart, hour: 18, minute: 30, length: 90, title: "Dinner with Sam", onWork: false),
            PlannedEvent(day: week, hour: 10, minute: 0, length: 60, title: "Planning", onWork: true),
            PlannedEvent(day: later(2), hour: 13, minute: 0, length: 30, title: "Dentist", onWork: false),
            PlannedEvent(day: later(4), hour: 16, minute: 0, length: 45, title: "Atlas index review", onWork: true),
        ]
        for (index, item) in plan.enumerated() {
            guard let start = calendar.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: item.day)
            else { continue }
            let event = AgendaEvent(
                identifier: "event-\(index)", id: "event-\(index)", title: item.title, start: start,
                end: start.addingTimeInterval(TimeInterval(item.length * 60)), isAllDay: false,
                calendarID: item.onWork ? "work" : "home", calendarTitle: item.onWork ? "Work" : "Home",
                color: item.onWork ? work : home, location: item.onWork ? "Zoom" : nil)
            events[calendar.startOfDay(for: start), default: []].append(event)
        }
        // EventKit answers in start order; the fake returns each day's list as stored.
        calendarStore.eventsByDayStart = events.mapValues { $0.sorted { $0.start < $1.start } }
    }

    private struct PlannedEvent {
        let day: Date
        let hour: Int
        let minute: Int
        let length: Int
        let title: String
        let onWork: Bool
    }

    /// One accepted "where you left off" record for the Daily Workspace hub, hashed against the vault copy.
    private func seedRestartRecord(directory: WorkspaceDirectory, vaultRoot: URL) throws {
        let hub = vaultRoot.appendingPathComponent(SnapshotVault.hubPath)
        let accepted = Date().addingTimeInterval(-26 * 3600)
        try RestartLedger(url: directory.restartLedgerURL).append(
            RestartRecord(
                projectSlug: "daily-workspace", createdAt: accepted.addingTimeInterval(-120), acceptedAt: accepted,
                decision: "Replace the shell with native macOS; keep the meaning rules.",
                nextAction: "Render the before snapshots, then build the native toolbar.",
                sources: [
                    SourceRef(
                        path: SnapshotVault.hubPath, sha256: try RestartLedger.sha256(ofFileAt: hub),
                        observedAt: accepted)
                ]))
    }
}

/// Mail rows shaped like the AppleScript source's output: [message id, subject, status marker].
enum SnapshotMail {
    static let couple: [[String]] = [
        ["<snap-1@mail.example>", "Invoice 2026-118 for the counters", MailOpenLoopReader.appleScriptFlagged],
        ["<snap-2@mail.example>", "Plumber: confirming Thursday 8:00", MailOpenLoopReader.appleScriptUnread],
    ]

    /// More than the reader's 100-row cap, mostly automated tracker mail with repeated subject prefixes.
    static var heavy: [[String]] {
        let trackers = (1...64).map { index -> [String] in
            let project = ["ATLAS", "DW", "GARDEN"][index % 3]
            return [
                "<tracker-\(index)@mail.example>", "[\(project)] Issue \(project)-\(100 + index) status updated",
                MailOpenLoopReader.appleScriptUnread,
            ]
        }
        let digests = (1...30).map { index in
            [
                "<digest-\(index)@mail.example>", "Weekly digest #\(index): what changed in your workspace",
                MailOpenLoopReader.appleScriptUnread,
            ]
        }
        let reviews = (1...8).map { index in
            [
                "<review-\(index)@mail.example>", "Review requested: harness part \(index)",
                MailOpenLoopReader.appleScriptFlagged,
            ]
        }
        return couple + trackers + digests + reviews
    }
}

/// Incomplete Apple reminders for the states where Reminders is allowed.
enum SnapshotReminders {
    static var some: [ReminderEntry] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let at = { (days: Int, hour: Int) in
            calendar.date(byAdding: DateComponents(day: days, hour: hour), to: today) ?? today
        }
        return [
            ReminderEntry(
                id: "snap-reminder-1", title: "Call the clinic about Friday", list: "Personal", due: at(0, 10)),
            ReminderEntry(id: "snap-reminder-2", title: "Return the library books", list: "Errands", due: at(-1, 0)),
            ReminderEntry(id: "snap-reminder-3", title: "Pick up seed potatoes", list: "Garden", due: nil),
        ]
    }
}
