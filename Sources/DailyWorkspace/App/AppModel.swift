import AppKit
import Combine
import DailyCore
import SwiftUI

/// Composition root and coordinator. Owns every store, wires system observers, and performs the
/// actions that span features (choosing a vault, opening notes, capture). Feature state lives in the stores.
@MainActor
final class AppModel: ObservableObject {
    let directory: WorkspaceDirectory
    let preferences: Preferences
    let navigation = AppNavigation()
    let vaultSession: VaultSession
    let document: NoteDocument
    let tasks: TaskStore
    let calendar: CalendarService
    let reminders: RemindersService
    let luuna: LuunaStore
    /// Help › Debug Log's live view of this app's own log.
    let debugLog: DebugLogCenter
    let luunaWork: LuunaWorkStore
    let luunaKnowledge: LuunaKnowledgeStore  // Projects › Expertise, Prompts and Roots
    let openLoops: OpenLoopsStore
    /// The connected Gmail account, a Mail source beside Apple Mail.
    let gmail: GmailAccount
    let mailSnoozes: MailSnoozeStore
    let projects: ProjectsStore
    let assistant: AssistantSession
    /// Whether the selected provider's key is saved, for Settings and the Assistant screen.
    let assistantKey: AssistantKey
    let restarts: RestartRecords
    let assistantContext: WorkspaceAssistantContext
    /// The Assistant's vault changes: review queue, history, audit journal and undo (`AppModel+Agent.swift`).
    let vaultChanges: VaultChanges
    let agentWorkspace: WorkspaceAgent
    /// The Assistant's long-term memory folder (app-owned, not the vault).
    let agentMemory: AgentMemory
    /// Saved, encrypted conversations.
    let conversationArchive: ConversationArchive
    let routines: RoutineScheduler
    /// The Sentinel: background hole-hunting while the app is open (`AppModel+Sentinel.swift`, docs/SENTINEL.md).
    let sentinel: SentinelScheduler
    /// The Sentinel's Luuna engine: its own token on the read-only `daily-workspace-sentinel` profile.
    let sentinelEngine: LuunaAgentEngine
    /// Vault, Luuna and calendar changes that ask the Sentinel for a sweep; nil until it is observed.
    var sentinelTriggers: SentinelTriggers?
    /// The Feed page: public AI news and lessons ranked for the person (`AppModel+Feed.swift`).
    let feed: FeedStore

    /// A problem with the saved Luuna settings (an unreadable token or host file), for Settings to show. Cleared by
    /// a successful `connectLuuna`.
    @Published var luunaSettingsNotice: String?

    @Published private(set) var systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    /// Changes at midnight and on time-zone changes so "today" re-evaluates.
    @Published private(set) var dayTick = Date()

    nonisolated(unsafe) private var pollTimer: Timer?
    nonisolated(unsafe) private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Where the Luuna origin and token are saved (`AppModel+Sources.swift`).
    let luunaSettings: LuunaSettings
    /// Saved token for the native read-only work projections; never exposed to views.
    var luunaWorkToken: String?
    /// A pending off-main Keychain read must not be reported as an unauthorized runtime.
    var luunaCredentialLoading = false
    var luunaCredentialGeneration = 0
    /// Follows `vaultSession` for Open Loops and Projects (`AppModel+Sources.swift`).
    var vaultSubscription: AnyCancellable?
    var luunaWorkSubscription: AnyCancellable?
    /// The vault and `AGENTS.md` hash the Assistant's conversation started with (`AppModel+Assistant.swift`).
    var assistantAgentsFingerprint: String?
    var assistantSubscriptions: Set<AnyCancellable> = []

    convenience init() {
        self.init(dependencies: .live)
    }

    init(dependencies: Dependencies) {
        directory = dependencies.directory
        preferences = Preferences(store: dependencies.settings, legacyDefaults: dependencies.legacyDefaults)
        debugLog = DebugLogCenter(file: DebugLogFile.standard(in: dependencies.directory))
        if dependencies.observesSystem { debugLog.setWritesFile(preferences.debugLogToFile) }
        vaultSession = VaultSession(preferences: preferences)
        document = NoteDocument(recovery: dependencies.recovery, autosaveDelay: dependencies.autosaveDelay)
        tasks = TaskStore(makePersistence: dependencies.makeTaskPersistence)
        calendar = CalendarService(store: dependencies.calendarStore)
        reminders = RemindersService(store: dependencies.reminderStore)
        luunaSettings = LuunaSettings(directory: dependencies.directory, keys: dependencies.luunaKeyStore)
        let saved = dependencies.observesSystem ? luunaSettings.loadHost() : luunaSettings.load()
        luuna = LuunaStore(reader: dependencies.luunaReader, origin: saved.origin, token: saved.token)
        luunaWork = LuunaWorkStore(reader: dependencies.luunaWorkReader)
        luunaWorkToken = saved.token
        luunaWork.connect(origin: saved.origin, token: saved.token, projectID: nil)
        luunaKnowledge = LuunaKnowledgeStore(reader: dependencies.luunaKnowledgeReader)
        luunaKnowledge.connect(origin: saved.origin, token: saved.token, projectID: nil)
        luunaSettingsNotice = saved.notice
        luunaCredentialLoading = dependencies.observesSystem
        openLoops = OpenLoopsStore(tasks: tasks, reminders: reminders, makeMail: dependencies.makeMail)
        gmail = GmailAccount()
        mailSnoozes = MailSnoozeStore(directory: dependencies.directory)
        if dependencies.observesSystem { Self.connect(gmail, to: openLoops) }
        projects = ProjectsStore(registry: AssociationRegistry(directory: dependencies.directory), luuna: luuna)
        let session = vaultSession
        let vaultRoot = { session.vault?.root }
        let ledger = RestartLedger(url: dependencies.directory.restartLedgerURL)
        assistantContext = WorkspaceAssistantContext(
            vaultRoot: vaultRoot, openLoops: openLoops, projects: projects, luunaWork: luunaWork,
            calendarStore: dependencies.calendarStore, ledger: ledger)
        assistantKey = AssistantKey(
            store: dependencies.assistantKeyStore, backgroundReads: dependencies.observesSystem,
            deferInitialRead: dependencies.observesSystem,
            openRouterStore: dependencies.openRouterKeyStore,
            agentTokenStore: dependencies.luunaKeyStore.account(LuunaAgentCredentials.tokenAccount))
        assistant = AssistantSession(
            transport: dependencies.agentTransport, keyStore: dependencies.assistantKeyStore,
            context: assistantContext, isEnabled: preferences.assistantEnabled,
            openRouterTransport: dependencies.openRouterTransport,
            openRouterKeyStore: dependencies.openRouterKeyStore,
            luunaEngine: Self.makeLuunaEngine(dependencies))
        restarts = RestartRecords(ledger: ledger, vaultRoot: vaultRoot)
        let prefs = preferences
        let memory = AgentMemory(root: dependencies.directory.agentMemoryFolder)
        agentMemory = memory
        vaultChanges = VaultChanges(
            store: VaultChangeStore(directory: dependencies.directory), vault: { session.vault }, editor: document,
            settings: { prefs.agent })
        agentWorkspace = WorkspaceAgent(changes: vaultChanges, memory: { memory }, settings: { prefs.agent })
        conversationArchive = ConversationArchive(
            folder: dependencies.directory.agentConversationsFolder, keyStore: dependencies.agentHistoryKeyStore,
            isEnabled: { prefs.agent.saveConversations }, retentionDays: { prefs.agent.conversationRetentionDays })
        routines = RoutineScheduler(
            store: RoutineStore(url: dependencies.directory.routinesURL),
            isEnabled: { prefs.agent.routines && prefs.assistantEnabled })
        sentinel = SentinelScheduler(
            store: SentinelLedgerStore(url: dependencies.directory.sentinelURL),
            isEnabled: { prefs.sentinel.enabled && prefs.assistantEnabled }, settings: { prefs.sentinel })
        sentinelEngine = Self.makeLuunaEngine(dependencies, account: LuunaAgentCredentials.sentinelTokenAccount)
        feed = FeedStore(
            fetcher: dependencies.feedFetcher, persistence: FeedPersistence(directory: dependencies.directory))

        vaultSession.resolve()
        document.attach(vaultSession.vault)
        if vaultSession.vault != nil { openToday(create: false) }
        observeAssistant()
        observeAgent(startRoutines: dependencies.observesSystem)
        observeSentinel(start: dependencies.observesSystem)
        observeFeed()
        observeVault(refreshNow: dependencies.observesSystem)
        if dependencies.observesSystem {
            startObserving()
            loadLuunaCredentialsInBackground(for: saved)
        }
    }

    deinit {
        pollTimer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }

    // MARK: Vault and notes

    func chooseVault() {
        guard let url = VaultSession.pickFolder() else { return }
        guard document.flushBeforeSwitching() else {
            navigation.section = .notes
            return
        }
        useVault(at: url)
    }

    /// Adopt `url` as the vault and open today's note if it exists.
    func useVault(at url: URL) {
        vaultSession.adopt(url)
        document.attach(vaultSession.vault)
        if vaultSession.vault != nil { openToday(create: false) }
    }

    /// Open (and by default create) today's note.
    func openToday(create: Bool = true, navigate: Bool = false) {
        if navigate { navigation.section = .notes }
        guard let vault = vaultSession.vault else {
            document.post("Choose a vault first.")
            return
        }
        let now = Date()
        let resolution: DailyNoteResolution
        do {
            resolution = try resolveDailyNote(for: now)
        } catch {
            document.post(error.localizedDescription)
            return
        }
        guard document.flushBeforeSwitching() else { return }
        do {
            let path = resolution.path
            let url = try vault.resolve(relativePath: path)
            let isNew = create && !vault.exists(url)
            let initialText = isNew ? Self.newDailyNoteText(for: resolution, in: vault, date: now) : dailyNoteHeader
            let result = try document.open(relativePath: path, createIfMissing: create, initialText: initialText)
            if result == .opened { preferences.rememberRecent(path) }
        } catch {
            Log.notes.error(
                "Opening today's note failed: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            document.post(error.localizedDescription)
        }
    }

    /// Open a vault-relative note in the editor.
    func openNote(_ path: String, navigate: Bool = true) {
        guard (path as NSString).pathExtension.lowercased() == "md" else {
            document.post("Only visible Markdown notes open in Daily Workspace.")
            return
        }
        if navigate { navigation.section = .notes }
        guard vaultSession.vault != nil, document.flushBeforeSwitching() else { return }
        do {
            switch try document.open(relativePath: path, createIfMissing: false, initialText: "") {
            case .opened: preferences.rememberRecent(path)
            case .alreadyOpen: break
            case .missing: document.post("“\(path)” is no longer in the vault.")
            }
        } catch {
            Log.notes.error(
                "Opening a note failed: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            document.post(error.localizedDescription)
        }
    }

    /// AppKit's synchronous quit hook: false keeps the app open so the user can resolve the note.
    func prepareToQuit() -> Bool { document.flushBeforeSwitching() }

    // MARK: Capture

    /// Save a thought as a task due today, or append it to today's note without switching the open note.
    /// `.captured` means the text is on disk; on `.rejected` nothing was kept, so the form keeps the draft.
    func capture(_ raw: String, to destination: CaptureDestination) -> CaptureOutcome {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .rejected("Type something to capture.") }
        switch destination {
        case .task:
            return tasks.add(title: text, due: today)
                ? .captured : .rejected(tasks.message ?? "The task could not be saved.")
        case .note:
            return appendToTodayNote("- \(text)\n")
        case .quickNotes, .inbox:
            return .rejected("Review the exact vault path and note text in Quick Capture before saving.")
        }
    }

    private func appendToTodayNote(_ block: String) -> CaptureOutcome {
        guard let vault = vaultSession.vault else { return .rejected("Choose a vault to capture notes.") }
        let now = Date()
        let resolution: DailyNoteResolution
        do {
            resolution = try resolveDailyNote(for: now)
        } catch {
            return .rejected(error.localizedDescription)
        }
        let path = resolution.path
        if document.relativePath == path {
            if document.append(block) { return .captured }
            switch document.saveState {
            case .failed(let why): return .rejected("Today's note could not be saved: \(why)")
            default: return .rejected(document.readOnlyReason ?? "Resolve the conflict on today's note in Notes first.")
            }
        }
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) { return .rejected(refusal) }
        do {
            let url = try vault.resolve(relativePath: path)
            let initialText =
                vault.exists(url) ? dailyNoteHeader : Self.newDailyNoteText(for: resolution, in: vault, date: now)
            try vault.append(block, to: url, creatingWith: initialText)
            Log.capture.info("Appended a capture to today's note on disk")
            return .captured
        } catch {
            Log.capture.error(
                "Capture to today's note failed: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            return .rejected("Could not add to today's note: \(error.localizedDescription)")
        }
    }
}

// MARK: System observers

extension AppModel {
    private func startObserving() {
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) {
            $0.systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            observe(.default, name) {
                $0.dayTick = Date()
                $0.calendar.reload()
            }
        }
        observe(.default, NSApplication.didBecomeActiveNotification) { model in
            model.document.checkExternalChange()
            model.calendar.reload()
            // Refresh Reminders, opted-in Mail and native Luuna observations on activation.
            model.refreshSources()
            model.assistantContext.invalidateNotes()
            model.syncAssistantVaultAgents()
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.document.checkExternalChange() }
        }
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ handler: @escaping @MainActor @Sendable (AppModel) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if let self { handler(self) }
            }
        }
        observers.append((center, token))
    }
}

// MARK: Today and the daily note

extension AppModel {
    /// The Assistant's opt-in Luuna run engine (docs/AGENT-RUNTIME.md).
    static func makeLuunaEngine(
        _ dependencies: Dependencies, account: String = LuunaAgentCredentials.tokenAccount
    ) -> LuunaAgentEngine {
        LuunaAgentEngine(
            credentials: LuunaAgentCredentials(keys: dependencies.luunaKeyStore, account: account),
            locator: dependencies.luunaAgentLocator, connector: dependencies.luunaAgentConnector)
    }

    var today: LocalDay {
        _ = dayTick
        return LocalDay(Date())
    }

    /// Vault-relative path of today's daily note, or nil without a vault or when it cannot be resolved.
    var todayNotePath: String? {
        _ = dayTick
        return try? resolveDailyNote(for: Date()).path
    }

    /// True only when the editor holds today's note, not whichever note was opened last.
    var isTodayNoteOpen: Bool {
        guard let path = todayNotePath else { return false }
        return document.relativePath == path
    }

    /// Where the daily note for `date` lives under the current settings. Reads `.obsidian/daily-notes.json`
    /// fresh each time, so a change made in Obsidian applies at once. Throws a user-facing reason on refusal.
    func resolveDailyNote(for date: Date) throws -> DailyNoteResolution {
        guard let vault = vaultSession.vault else { throw VaultError.io("Choose a vault first.") }
        return try preferences.dailyNoteResolver.resolve(in: vault, for: date)
    }

    /// The Assistant's view of the daily note for `day`: its path and the text a new one starts with (the rendered
    /// template, which only the review queue shows). Today uses the current time, so `{{time}}` reads naturally.
    static func dailyNoteTarget(for day: LocalDay, vault: NoteVault?, preferences: Preferences) throws
        -> DailyNoteTarget
    {
        guard let vault else { throw ToolFailure("No vault is selected and authorized.") }
        let date = moment(of: day)
        let resolution = try preferences.dailyNoteResolver.resolve(in: vault, for: date)
        return DailyNoteTarget(
            path: resolution.path, newNoteText: newDailyNoteText(for: resolution, in: vault, date: date))
    }

    /// Where the daily note for `day` lives, without reading its template.
    static func dailyNotePath(for day: LocalDay, vault: NoteVault?, preferences: Preferences) throws -> String {
        guard let vault else { throw ToolFailure("No vault is selected and authorized.") }
        return try preferences.dailyNoteResolver.resolve(in: vault, for: moment(of: day)).path
    }

    /// Now when `day` is today, else the start of `day`.
    private static func moment(of day: LocalDay) -> Date {
        let now = Date()
        return LocalDay(now) == day ? now : (day.date(in: .current) ?? now)
    }

    /// The vault's Obsidian daily-note settings for Settings to show: nil without a vault, `.success(nil)`
    /// when the vault has no `.obsidian/daily-notes.json`.
    var obsidianDailyNotes: Result<ObsidianDailyNotes?, Error>? {
        guard let vault = vaultSession.vault else { return nil }
        return Result { try ObsidianDailyNotes.load(from: vault) }
    }

    private var dailyNoteHeader: String { "# \(LocalDay(Date()))\n\n" }

    /// Text for a new daily note: the configured Obsidian template rendered for `date` when it can be read,
    /// otherwise the plain date header. The template file is only read, never written.
    static func newDailyNoteText(for resolution: DailyNoteResolution, in vault: NoteVault, date: Date) -> String {
        let dailyNoteHeader = "# \(LocalDay(date))\n\n"
        guard let templatePath = resolution.templatePath else { return dailyNoteHeader }
        do {
            guard let body = try ObsidianDailyNotes.readTemplate(at: templatePath, in: vault) else {
                Log.notes.notice("Daily-note template not found at \(templatePath, privacy: .private)")
                return dailyNoteHeader
            }
            return ObsidianDailyNotes.render(template: body, title: resolution.title, date: date)
        } catch {
            Log.notes.error(
                "Daily-note template could not be read: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            return dailyNoteHeader
        }
    }
}
