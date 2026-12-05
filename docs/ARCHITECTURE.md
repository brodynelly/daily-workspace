# Architecture

> Implementation inventory, 2026-11-13: Luuna/Missions owns project issues and plans; project Markdown owns context. Org remains external and its app reader has been removed by owner request. Luuna readers use read-only, fixed-argv CLI JSON. T00 B/E approve only path-scoped, reviewed Markdown saves; the owner declined Luuna and automation writes.

Daily Workspace is a Swift package with five code targets and four test targets:

| Target | Kind | Contents |
| --- | --- | --- |
| `DailyCore` | library target (not a product) | Foundation-only caret physics, vault safety and search, project hubs, source observations, native Luuna JSON projections, local tasks, dates and QuickPanel search. |
| `AgentSessionsCore` | library target (not a product) | Agent session tracking ([AGENT-SESSIONS.md](AGENT-SESSIONS.md)): store schema, agent log parsers, Claude registry, process identity, merge, prices. Foundation plus system SQLite3/notify; shared by `agentctl` (writer) and the app (read-only). |
| `DailyWorkspace` | executable | SwiftUI + AppKit app, feature stores and adapters, QuickPanel and same-user socket service. `Resources/Info.plist` is embedded with a linker flag for EventKit. |
| `DailyControl` (`daily`) | executable | Local control CLI; sends allowlisted JSON panel commands to the app's Unix socket. |
| `AgentControl` (`agentctl`) | executable | The only writer of `~/.local/state/agent-sessions/`: agent hooks and adapters call it; `scan`, `list`, `usage`, `doctor`. Installed standalone by `scripts/install_agentctl.sh`, never run by the app. |
| `DailyCoreTests` | tests | Core logic. |
| `AgentSessionsCoreTests`, `AgentControlTests` | tests | Parsers, store, merge and privacy against synthetic logs; `agentctl` as a subprocess. |
| `DailyWorkspaceTests` | tests | Stores, adapters and Assistant against fakes and synthetic fixtures. |

## Source tree

```
Sources/DailyCore/
  Caret/          CriticallyDampedSpring, CaretAnimator, CaretPreset (+ CaretEffect)
  Vault/          NoteVault (load/create/save/append, conflict detection, path containment),
                  DailyNoteTemplate (+ DailyNoteSource, DailyNoteResolver), MomentFormat, ObsidianDailyNotes,
                  VaultIndex (search, backlinks; opt-in scoped scan), VaultScope (exclusions before reads)
  Loops/          OpenLoop, LoopAuthority, SourceState, SourceObservation, JSONValue (lossless decoded JSON).
                  Historical Org/Seeds/Plot parsers are retired.
  Tasks/          TaskList (transitions), TaskPersistence (tasks.json; a corrupt file is moved aside)
  Agent/          PrivateFile (0600 atomic writes, torn-line-safe appends, move-aside), AgentMemory,
                  AgentRoutine + RoutineStore, VaultChange + VaultChangeStore, LineDiff, VaultJournalEntry
  Projects/       ProjectHub, ProjectHubReader (hubs under 01-projects), Frontmatter, MarkdownOutline
  Luuna/          LuunaOrigin (loopback-only), LuunaModels, LuunaObservation, LuunaBoardModels,
                  LuunaRunModels, ProjectAssociation, AssociationRegistry (+ LuunaHostAccessStore),
                  WorkspaceDirectory+Luuna
  QuickPanel/     QuickPanelSearch
  Feed/           FeedModels (FeedSource, FeedEntry, FeedSettings, FeedState), FeedParser (RSS 2.0, RSS 1.0, Atom;
                  no external entities; plain, bounded text), FeedRanker (+ FeedInterests, ProjectActivity),
                  FeedPersistence (feed.json read-only, feed-state.json app-written)
  Storage/        WorkspaceDirectory (~/.config/daily-workspace, legacy adoption), WorkspaceSettings + SettingsPersistence,
                  ShortcutBinding (portable persisted one/two-stroke bindings), RestartLedger (append-only JSONL), WorkspaceDirectory+Ledger,
                  AgentSettings, AssistantRuntimeSettings
  LocalDay.swift  time-zone-free calendar day

Sources/DailyWorkspace/
  App/            DailyWorkspaceApp, AppModel (+Dependencies, +Sources, +Assistant, +Agent): composition root,
                  cross-feature actions and observers; AppSection (seven screens), AppNavigation, WindowID,
                  AppCommand, CommandRunner, WorkspaceCommands, Preferences, RootView (+ ScreenInspectorView,
                  InspectorColumn), SidebarToggle (SidebarToggleAction, SidebarFitting), WorkspaceAppDelegate
    Keyboard/     KeyboardShortcutCatalog, ShortcutBinding+AppKit, MainWindowShortcutRouter/KeyboardMonitor
  Features/
    Today/          TodayView, TodaySummary (TodayHeader: the date and the count strip), TodayLayout (TodaySection,
                    TodayRows, TodayColumns), TodayAgendaSection (+ CalendarConnect), TodayDue (+Section),
                    TodayNotePanel (+ TodayVaultConnect; the preview is the shared MarkdownBlocksView),
                    TodayCapture, TodayBlockersSection
    Projects/       ProjectsStore, ProjectsView (ProjectList, ProjectsLayout),
                    ProjectDetailCard (ProjectFact), ProjectGoalText, ProjectRepositoriesPanel (PathRow, PathText,
                    PathActions), ProjectRestartSection (hub context, associations, restart records)
    OpenLoops/      OpenLoopsStore (+Badge; local, Reminders, opted-in Mail), MailOpenLoopReader, OpenLoopsView,
                    OpenLoopsSourceStrip + LoopSourceSummary, OpenLoopsSections (+ MailSubjectGroup),
                    OpenLoopsList, OpenLoopRow, LoopMetaLine (the date line shared with Today), OpenLoopsFilter,
                    LoopTone (+ LoopTiming), ObservedSource, LoopComposer, OpenLoop+SourceLink
    Notes/          NoteDocument (autosave, external changes, conflicts), RecoveryStore, NotesView (NotesPage),
                    NotesBrowser, NotesLayout (ReadableColumn, NoteBrowserItem and its action, NoteBrowserAction),
                    NoteEditorPane (NoteMessageBar,
                    NoteStatusBar), ConflictBanner, SaveStatusLabel, NotePreviewView, BacklinksView,
                    VaultNoteReview (+Sheet)
    Notes/Editor/   MarkdownEditor (15 pt MarkdownStyler), CaretTextView, CaretPreset+Display
    Search/         VaultSearchModel (+ SearchExcerpt), SearchResultsSection (inside the note list; the field is the
                    shared SearchField)
    Calendar/       CalendarService (selected-day and week EventKit reads), CalendarStore (+ EventKitCalendarStore),
                    CalendarView, CalendarAccessBanner, CalendarWeekView (hour grid), CalendarGrid (grid
                    arithmetic, CalendarWeekPlacement, openingTarget), CalendarMonthRail (month and
                    day agenda), AgendaList (AgendaEventRow, shared with Today), EventEditorView
    Assistant/      The read side of the Assistant, one folder per layer (each layer only calls the one below it):
      Views/        AssistantView, AssistantInspector (Ask AI), AssistantDetailsInspector (+ AssistantRail),
                    AssistantTranscript, AssistantComposer, AssistantSources (source chips), AssistantSuggestions,
                    ToolCallsView
      Session/      AssistantSession (+Loop, +Runtime, +Durable): the manual tool loop and transcript;
                    AssistantConversation/AssistantTurn, AssistantPrompt, AssistantPageFocus, AssistantKey,
                    AssistantVoiceService
      Tools/        AssistantTools (definitions), AssistantToolRunner (+Agent), VaultReadPolicy,
                    WorkspaceAssistantContext (the tools over the app's real sources)
      Transport/    AgentTransport (protocol, AgentRequest/Message/Error), AnthropicClient, OpenRouterClient,
                    MessagesAPIClient (shared SSE path), RetryingAgentTransport, AgentStream (+Accumulator),
                    AgentRuntime (limits, run events, deadlines), AgentUsage, OrderedJSON (byte-stable bodies)
      Restart/      RestartRecords, RestartPanel, RestartReviewSheet; cited draft handoff to Notes
    Agent/          The Assistant's write side: VaultChanges (review queue, undo, hash-only journal),
                    WorkspaceAgent, AgentWorkspace, AgentCapabilities, ConversationArchive, RoutineScheduler,
                    AgentChangesView
    Luuna/          LuunaCLIReader (fixed read-only JSON commands), LuunaRuntimeReading (shared protocol,
                    connection/errors), LuunaStore, LuunaWorkStore, LuunaRunFollower,
                    LuunaProjectPanel, LuunaProjectWork (board and tickets), LuunaSettingsView, LuunaStatusWords
    QuickPanel/     The reusable keyboard-first panel, grouped by responsibility:
      Controller/   QuickPanelController (+Rows, +Keyboard, +VimKeys, +Menus, +Interactions, +Placement),
                    QuickPanelZoom, QuickPanelControlServer and QuickPanelControlConfiguration (same-user socket)
      Data/         QuickPanelDataProvider (+Parsing), QuickPanelDataActions, QuickPanelCommandRunner (fixed argv),
                    QuickPanelIntegrations, QuickPanelSystemActions, QuickPanelAttention, QuickPanelCalendar,
                    QuickPanelRex, QuickPanelFixtureTransport, KittyQuickAccessBorder
      Skin/         QuickPanelPascalSkin (+Details), QuickPanelPascalTheme (panel palette, type, panes),
                    QuickPanelStatsBar, QuickPanelCommandPalette, QuickPanelKeyCaps,
                    QuickPanelFont, QuickPanelRoute+Detail
      AI/           QuickPanelAIPage, QuickPanelAIPopup, QuickPanelAIChats, QuickPanelAIList, QuickPanelMarkdown,
                    QuickPanelModelCatalog
      Workspace/    QuickPanelWorkspacePage, QuickPanelWorkspaceTabs (+TabViews), QuickPanelWorkspaceInsights,
                    Git tab (QuickPanelGitHub (+Operations), QuickPanelGitModels), Harness tab (QuickPanelHarness
                    (+Discovery), QuickPanelHarnessView)
      Monitor/      QuickPanelMonitor, QuickPanelMonitorSampler, QuickPanelMonitorViews (read-only, never signals)
      Music/        QuickPanelMusic, QuickPanelMusicBridge
      Agents/       QuickPanelAgentSessions (+Rows, +Attention), QuickPanelSessionAttention, session board
                    (QuickPanelController+SessionBoard, QuickPanelSessionBoardView/Parts, QuickPanelBoardFormat),
                    QuickPanelController+Sources, QuickPanelFileEvents (read-only over AgentSessionsCore)
      Daily/        QuickPanelDaily (+Format, +Keys, +View): today's note, the week's daily notes and the inbox;
                    QuickPanelKittyEditor
    Feed/           FeedStore (parallel fetch, ranked list, read marks, reading list), FeedFetcher (URLSession,
                    https only), FeedView, FeedRow, FeedCatchUpPanel, FeedCatchUp (+ FeedLesson, FeedBriefing)
    Onboarding/     OnboardingFlow (OnboardingGate, OnboardingActions, OnboardingFlow), OnboardingSheet (the
                    firstLaunchOnboarding() modifier on RootView, the sheet chrome), OnboardingSteps (OnboardingCopy,
                    the four pages)
    Tasks/          TaskStore, TaskEditSheet (local tasks), DueDateText (the one due-date formatter)
    Reminders/      RemindersService, ReminderStore (+ EventKitReminderStore)
    Capture/        CaptureForm (sheet and window; CaptureDestinationPicker, shared with Today), CaptureMenu,
                    GlobalCaptureShortcut
    CommandPalette/ CommandPaletteView (PaletteSection: filtering and grouping; PaletteRow)
    Settings/       SettingsView (SettingsTab, SettingsForm, SettingsPathRow, SettingsNote) → Vault (SectionFooter,
                    IdentityValueRow), Editor, Keyboard, AI, Luuna, Permissions tabs;
                    KeyboardShortcutsSettingsView (searchable bindings; ShortcutRecordingView, the key recorder)
  Shared/
    Theme/          ColorTokens, Theme (Theme, Radius, Space, Metrics, Motion), Typography (TextRole),
                    Iconography (IconRole), Surfaces (.surface(…), WorkspaceTheme), BundledFonts (Quick Panel fonts)
    Components/     Page and PageHeader, Feedback (EmptyState, Callout, ReasonNote, NextStepNote), Panel (Panel,
                    Tray, SectionHeading, Hairline), Records, Stats (StatGrid, Facts), StatusBadge (+ Tag, Kbd), Tone,
                    ShortId, fields (SearchField), FormSheet, TextArea, IconButton (RowIconButton), ChipFlow, native buttons, MarkdownBlocks, NotePath, PermissionPrompt
                    (+ PermissionFixButton), PermissionEmptyState, VaultStatusView (see Shared components)
    Shell/          WorkspaceSidebar (native source list, Settings, vault line, badge), WorkspaceToolbar
                    (screenToolbar/screenTitle, ToolbarFit, Go to… field, Ask AI and Capture)
    Vault/          VaultSession (security-scoped bookmark), VaultSession+Status
    Logging/        Log (os.Logger channels)
    APIKeyStore.swift Keychain API keys for Assistant and Luuna

Sources/DailyControl/main.swift    same-user panel control client
Resources/                     Info.plist; DailyWorkspace.entitlements (see RELEASING.md); Fonts/ (Outfit, a choosable Quick Panel font, + licenses/provenance), VGA.ttf.base64 (decoded and SHA-256 verified into the generated app as VGA.ttf by scripts/bundle.sh).
```

## Main window

The main window is a native macOS shell. The contract, and what shipped differently, is
[proposals/native-ui-overhaul.md](proposals/native-ui-overhaul.md). It replaced the Luuna web-port shell: the custom
56 pt top bar under a hidden window toolbar, the hand-drawn sidebar, the manually overlaid AI sidebar and the Outfit
headings are gone from the main window. The Quick Panel keeps its own Pascal style and fonts (`Space` tokens,
`BundledFonts`); nothing in the shell changes it.

**Meaning rules.** The look is native; Luuna's meaning rules stay:
- Green is earned: the success tone only for verified, authorised or live-authenticated states, never for "done".
- Every state is a tone colour, a shape mark and words (`Tone`, `ToneMark`, `StatusBadge`). Colour is never the
  only signal.
- A failure or blocked source says what happened, then the one action that fixes it.
- The accent means the person acts: at most one `.primary` button per view.
- Every item shows its native source and status from its adapter, never from model text. Every source keeps its
  distinct states; an inaccessible source is never shown as "nothing to do".
- Identities (paths, ids, hashes) are never retyped or silently cut. Lists show a human name; the whole identity is
  in the detail view, the inspector, the tooltip (`.help`) and the accessibility value, selectable and copyable.
- Colours keep their Luuna `ColorToken` values in light and dark with their contrast tests (`DesignSystemTests`,
  `ComponentStyleTests`); a new token needs both schemes and a contrast test. Views use tokens, never literals.
  With Increase Contrast on, the tokens that carry `ColorToken.increasedContrast` (hairlines, borders, muted and
  disabled text) take stronger values borrowed from other Luuna tokens; `DesignSystemTests` checks them at 3:1 for
  lines and 4.5:1 for text.

**Split view.** `RootView` is a `NavigationSplitView`. The sidebar column is `WorkspaceSidebar`: a
`List(selection:)` in `.listStyle(.sidebar)` (system material, selection highlight, keyboard navigation, the system
sidebar toggle) with the seven `AppSection` screens, then Settings and the vault status line pinned at the bottom as a
second source list (`safeAreaInset(edge: .bottom)`, as tall as two rows at the person's sidebar icon size:
`WorkspaceSidebar.footerHeight`). The detail column shows the current screen, or Settings in its place, on
`Theme.surface`, given exactly the column's size and clipped to it. The sidebar is 180–280 pt (ideal 210), the detail
column at least 360 pt, the window at least 760×540.

**Sidebar badge.** Only Open Loops has a badge, and only when its count is exact: `OpenLoopsStore.needsYouCount`
counts the not-done local tasks and reminders and the flagged Mail rows of `OpenLoopsStore.authorities` (Local,
Reminders, Mail); unread mail never counts. It is nil, so no badge, when any of those sources is not read yet,
partial (a capped Mail read), unavailable, refused or uninitialized; a source that is not connected (unauthorized,
unsupported) adds nothing. No badge is better than a wrong one. Luuna items are not in this store and are not
counted; `WorkspaceShellTests.testBadgeCountsOnlyThisStoresSources` pins the list.

**Unified toolbar.** The scene uses `.windowToolbarStyle(.unified)`. Left to right: the system sidebar toggle, Back
(only over Settings), the window title and subtitle, the Go to… field (principal: opens the command palette, shows
⌘K, and shows "Go to: T P O N C A F" with a keyboard mark while a Go chord waits for its second key), the screen's own
actions, then Ask AI (`sparkles`, toggles the AI inspector) and Capture.
- Every screen calls `screenTitle(_:subtitle:)`, never `.navigationTitle` directly. The title is the screen's name
  or the thing it shows (the open note, the selected project); a subtitle only where it carries information (Open
  Loops' due and overdue counts, the Assistant's question count), never a description.
- Every screen, and Settings, calls `screenToolbar { … }` exactly once on its outermost view, `screenToolbar()`
  when it has no actions. The modifier declares the screen's items and then Ask AI and Capture in one toolbar,
  because SwiftUI lists items declared on an outer view before inner ones: a bare `.toolbar` for screen actions
  would land after Capture. `ScreenDeclaresShellItemsKey` lets `RootView` add the trailing items itself only for a
  screen that forgot. `screenToolbarContent { }` is the escape hatch for other placements; it does not fold.
- Toolbar items are plain `Button`, `Toggle`, `Menu`, `ControlGroup` or `SegmentedControl` views with a
  `Label(title, systemImage:)` and a `.help` naming the action and its shortcut. No button styles or accent, and
  never a `Spacer` inside an item (macOS silently drops the item). An action that cannot apply, such as one for a
  source that is not connected, is hidden rather than disabled.
- `ToolbarFit` (`@Environment(\.toolbarFit)`) is computed from the window width less the sidebar, or less 150 pt
  of traffic lights while the sidebar is hidden. `.wide` (room ≥ 900 pt) shows a 240 pt Go to… field, `.regular`
  (≥ 760) a 170 pt one, `.compact` (≥ 560) a Go to… icon button, and `.narrow` also folds the screen's items into
  one More menu (`\.inToolbarOverflow` makes a `SegmentedControl` an inline picker and a `Toggle` a checkmark
  item). Ask AI and Capture always stay; on macOS 26.1 and later they also have the highest overflow priority.

**One inspector.** The detail column carries the window's only `.inspector`, laid out by `InspectorColumn` at
exactly the column's size (280–460 pt, ideal 340). It shows the AI conversation (`AssistantInspector`) or the
current screen's own content (`ScreenInspector`, drawn by `ScreenInspectorView`): `.backlinks` (Notes,
`BacklinksView`) and `.conversationDetails` (Assistant, `AssistantDetailsInspector`). A screen never adds its own
`.inspector`, because a nested one mislays the detail column; it binds a toolbar `Toggle` to
`AppNavigation.inspectorToggle(_:)`. A new case goes in `ScreenInspector` (App/AppSection.swift) and
`ScreenInspectorView` (App/RootView.swift). The rules:
- The AI conversation and a screen inspector are mutually exclusive.
- A screen inspector closes only when the section changes; same-screen navigation (a note opened from Backlinks)
  keeps it. Nothing is shown in the inspector over Settings.
- Ask AI is hidden, and `?` does nothing, over Settings and on the Assistant screen, which is the conversation
  itself (`AppNavigation.askAIAvailable`). `showingAssistantPanel` stays set, so the AI inspector comes back on the
  next screen; `assistantInspectorShown` says whether it is visible now.
- Below `Metrics.threeColumnWidth` (1100 pt) the open inspector hides the sidebar and brings it back when it closes
  or the window widens; a sidebar the person shows while the inspector is open stays until the inspector closes
  (`SidebarFitting`).

**Pages.** A screen lays itself out in `Page(width:scrolls:)` (Shared/Components/PageHeader.swift): `.regular` is a
centred column up to 1080 pt (Today, Open Loops), `.fill` the whole width (Projects, Notes, Calendar), `.reading` a
centred 720 pt measure (the Assistant transcript, prose). The padding is 20 pt at the top and 24 pt at the sides and
bottom, with 20 pt between blocks. `scrolls: false` gives exactly the offered height to content that scrolls itself
(the editor, the Assistant). Settings forms centre their own 680 pt column (`SettingsForm`). There is no description
sentence under titles (`AppSection.description` is for the palette, Help and VoiceOver), and `PageHeader` appears
only where an in-content title adds information the window title lacks (Today's date, a record's name in a detail
column). Screen-wide actions are toolbar items.

**Empty, permission and error states.** `EmptyState(_:description:systemImage:tone:action:)`
(Shared/Components/Feedback.swift) is the one compact state: an icon, a title, one sentence (what happened, then
the fix) and at most one action, leading- and top-aligned where the content would start, never in a centring
frame. `tone:` adds the state's `ToneMark` for permission and failure states. `PermissionEmptyState` and
`VaultStatusView(.fullScreen)` wrap it. Calendar is the exception by design: its grid stays laid out under
`CalendarAccessBanner`.

**Type.** The system font (SF Pro, and SF Mono for identities) on the macOS scale, through `TextRole` (the case names
are Luuna's, so call sites kept compiling): body 13/16, bodyStrong 13/16 semibold, bodySmall 12/15, label 13/16
medium, caption 11/14, overline 11/14 semibold, mono 12/16, sectionTitle 15/20 semibold, metric and pageTitle 22/26
semibold (`DesignSystemTests.testTypeRolesFollowTheMacOSScale`,
`WorkspaceShellTests.testTypeRolesUseTheSystemFontOnly`). The Notes editor body is 15 pt. Secondary text is
`Theme.inkMuted`, which is contrast-tested, not SwiftUI `.secondary`, which fails AA on white.

**Keyboard.** `MainWindowKeyboardMonitor` and `MainWindowShortcutRouter` resolve single keys and Go chords outside
text fields; two-key rebindings reach `RootView.performShortcut`. ⌃⌘S (`sidebar.toggle`) is View › Hide/Show
Sidebar, published through `focusedSceneValue`. Esc leaves Settings when focus is outside a text field.
`MainWindowShortcutRouter.routedSingleKeyIDs` (Previous and Next week, Stop, among others) are handled by the router
before the toolbar buttons, so they still work while a narrow toolbar folds those buttons into More; `whileTypingIDs`
(Stop) also work while a text field has focus, when bound to one ⌘ or ⌃ key, and only while an answer streams.

The catalogue of tokens and components, and the Quick Panel's separate Pascal theme, is in
[DESIGN-SYSTEM.md](DESIGN-SYSTEM.md).

**Where new code goes:**
- A feature's views, store and service live together under `Features/<Feature>/`. Once a feature passes about
  fifteen files, group them in subfolders by layer or responsibility (as `Assistant/` and `QuickPanel/` do), never
  by file kind across features. SwiftPM ignores folders, so a move never changes access control or behaviour.
- Anything used by two or more features goes in `Shared/`.
- Logic that needs no UI or system framework goes in `DailyCore`, with tests.

## Screens

How each screen is built. Its views, store and service are under `Features/<Feature>/`.

**Today** (`Page(.regular)`). `TodayHeader` shows the date as the in-content title with the `TodaySummary` count
strip beside it (under it when narrow). `TodayColumns` puts Agenda beside Due today, then Today's note beside
Capture, stacked when narrow, and `TodayBlockersSection` (from Luuna) follows; all are built from `TodaySection`
and `TodayRows` (TodayLayout.swift). Capture is the view's one accent action, so the vault and Calendar connect
states use secondary buttons. Each count tile is a quiet button that opens the screen listing what it counts
(`TodayStat.destination`: Calendar, or Open Loops). The agenda reads against the clock (`AgendaTiming`, re-read each
minute): past events in the muted ink, the current one "Now" with an accent dot, the next one "Next · in 25 min";
all-day events get neither; the no-vault state sits in the Today's note section, where the note would be. The note
preview renders the first 12 lines with the shared `MarkdownBlocksView` (as Notes does, so code fences and rules read
the same), draws checkbox lines as static glyphs, never as tasks, and makes only http and https links clickable
(`webLinksOnly`). Due rows use Open Loops' row anatomy: a leading checkbox for local tasks (reminders are
completed only on Open Loops, which asks first), Open Loops' date line (`LoopMetaLine`) and the owner as a trailing
caption; agenda rows (`AgendaEventRow`) are read-only. The fourth count is Needs you: the Open Loops sidebar badge's
number (`OpenLoopsStore.needsYouCount`), or "—" with the reason from `needsYouGap` whenever the badge is hidden.
Project blockers carry their Luuna tone and mark.

**Projects** (`Page(.fill)`). `ProjectList` shows project names with a quiet "Updated yesterday" line from the newest
note's file date (`ProjectList.updated`; the path is in the tooltip and accessibility value) with the shared `SearchField` beside `ProjectDetailCard`, which is resume-first: the goal (`ProjectGoalText`, the
first paragraph with Show more and Show less), `ProjectRestartSection` ("Where you left off"), Decisions and
unknowns, for a bound project `LuunaProjectPanel` with `LuunaProjectWork` (board lanes and tickets; a ticket opens in
place), `ProjectRepositoriesPanel` (checkouts added only through the folders-only `NSOpenPanel` sheet, paths with
Show in Finder and Copy path), and last the Details panel: the facts in one term column (`ProjectFact`, `FactRow`;
the project note path whole). `ProjectsLayout`
folds the list away while a project is selected once a 240 pt list and a 440 pt detail no longer fit; the toolbar's
Project list toggle brings it back. Toolbar: Project list, Open in Notes and Refresh (hidden without a vault).
Native Luuna values (ticket status, agent run state, component status) show verbatim beside a presentation tone from
`LuunaStatusWords.tone(forNative:)`, which is never success and neutral for unknown values.
`ProjectsStore.wholeGoal` is the screen's one extra vault read: when Show more needs a goal that the reader's
600-character bound cut, it reads that hub file again, read-only, through `VaultReadPolicy` (in scope, inside the
vault, never through a symlink or into a nested repository), off the main actor, and drops the result if the vault
changed. `ProjectsStore.hubs` keeps the bounded goals, because the
Assistant's project tool reads them.

**Open Loops** (`Page(.regular)`).
- `OpenLoopsView`: the page, the toolbar (Filter menu, Refresh, and New task; while Reminders is allowed, a New
  pull-down whose primary action is New task and whose menu adds New reminder), empty states, the edit sheet and the
  delete confirmation. The window subtitle carries the due-today and overdue counts.
- `OpenLoopsSourceStrip` with `LoopSourceSummary`: a pure model of each source's state words, tone, detail and one
  `Fix` (`allowReminders`, `openRemindersPrivacy`, `openMailSettings`, `openAutomationPrivacy`). The fixes request
  access or navigate; they never enable a source.
- `OpenLoopsSections` with `MailSubjectGroup`: pure presentation sections (Needs you: local tasks, reminders, then
  flagged mail; Unread mail; Other; Done) and unread mail grouped by subject (words with digits masked, Re:/Fwd:
  dropped, case ignored). Grouping never decides a status or a section. Subject groups are plain rows with a
  chevron, their messages indented under them, so every row keeps the same leading edge.
- `NeedsYouGroup`: "Needs you" split by the owner's own dates into Overdue, Today, Upcoming, No date and Flagged
  mail, drawn as unselectable captions with counts inside the one Needs you section (order inside a bucket kept;
  the arrow keys skip the captions). Presentation only.
- `OpenLoopsList`: a native `List` with keyboard triage. Space completes or reopens a local task or toggles a mail
  group, and asks before completing a reminder in Apple Reminders; Return or a double-click edits a local task or
  toggles a group; Delete asks to delete a local task. Checkboxes appear only on rows that can complete; Mail rows
  have no actions.
- `OpenLoopRow`: closure actions; edit and delete appear on hover and stay in the context menu, on the keyboard and
  as VoiceOver actions. Ordinary open statuses (local `open`, Reminders `incomplete`, Mail `Flagged`/`Unread`) are
  neutral; urgency is in the date line (`LoopMetaLine`, `DueDateText`: "Due Nov 24", then "overdue" in the danger
  tone or "today" in the attention tone, from `LoopTiming`), and the source's raw date text is its tooltip.
- The Filter menu offers All, Local, Reminders and Mail (`LoopSourceFilter.offered`), the sources this store reads.
- `MailOpenLoopReader` turns the AppleScript row markers (`appleScriptFlagged`, `appleScriptUnread`, which stay the
  `MailResponseSource` row contract) into Mail's own words, "Flagged" and "Unread" (`flaggedStatus`,
  `unreadStatus`), at its output; the words are never accepted as input. A read that reached `maximumRows` (100)
  carries `cappedIssue` (`isCapped`) and stays `.partial`: the strip says "100+ messages, capped", Mail-dependent
  counts gain a "+", and the sidebar badge is hidden.

**Notes** (`Page(.fill, scrolls: false)`).
- `NotesView`/`NotesPage`: the layout, the toolbar and the review sheet. The toolbar has Note list, Preview and
  Backlinks (all three hidden without a usable vault), plus Review Assistant draft and Discard draft while an
  Assistant draft is waiting.
- `NotesBrowser`: a native `List` with Today, Recent and Projects sections, and the search results section while
  searching (`NoteBrowserRow`, `BrowserStatusRow`, `ProjectNotesStatus`; the context menu has Open and Copy path).
  A click opens a note; the arrow keys only move the highlight, and Return or a double-click opens it
  (`NoteBrowserItem.action` and `NoteBrowserAction`), so browsing never reorders Recent or rewrites `settings.json`.
  A missing today's note is created only by its Create button, Return, a double-click or "Create today's note",
  never by selecting the row.
- `NotesLayout`: the list starts hidden when the page is narrower than 640 pt, or 960 pt while the preview shows
  (the Note list toggle shows it, and search always does); `ReadableColumn` centres the 680 pt text column;
  `NoteBrowserItem` is the row identity. Preview and Backlinks appear only while a note is open.
- `NoteEditorPane`: `MarkdownEditor`, `NoteMessageBar` and `NoteStatusBar` (path, character count and save
  status). `MarkdownStyler` sets the 15 pt body and draws heading marks muted (attributes only; the text is
  unchanged). `CaretTextView` shows a newly opened note from its start.
- `NotePreviewView`: read-only `MarkdownBlocksView` with the editor's heading sizes and the note's front matter.
  Editor and preview split evenly in an `HStack`: an `HSplitView` at the page's top edge extends under the unified
  toolbar and hides the note's first lines.
- `BacklinksView` (scoped `BacklinkResult`) in the window inspector, and `ConflictBanner` (Reload from disk, Keep
  my version, Show recovery folder).
- Search lives in the list's shared `SearchField`: ⇧⌘F focuses it, Esc clears it and then leaves search, Return
  opens the first result. A partly read vault says how many folders or notes could not be read, never "no notes" or
  "No notes match"; Backlinks does the same. `VaultSearchModel` reads with `VaultIndex.scan(root:scope: .standard)` off
  the main actor, drops stale reads by generation and forgets the index on a vault change; `SearchExcerpt` makes the
  one-line excerpt. The separate Search page (`SearchView`) is removed. Notes search and Backlinks never read
  excluded vault paths (`SearchScopeTests` checks the fixture canaries).

**Calendar** (`Page(.fill)`). The month is the page's leading title (a popover chevron when narrow); the week's
actions are toolbar items (Previous week, Today, Next week, New event; ⌘← and ⌘→). `CalendarWeekView` is always laid
out. While the shown week holds today it opens where the clock can be seen (`CalendarGrid.openingTarget`, read once
layout is done: the hour before now early in the day, now's hour centred when it is below the visible hours,
otherwise 7 AM) and scrolls there again when you return to that week; another week opens at 7 AM. The current-time
line and today's marker use the accent, not red, so red stays the danger tone's. Editable event blocks and rail rows
take keyboard focus (`.focusable(interactions: .activate)`), draw a focus ring and open the editor on Return or
Space. Without access, `CalendarAccessBanner` (one sentence and Allow access… or Open System Settings, as
`PermissionEmptyState` offers per status) sits over an empty grid that VoiceOver skips: the day header stays legible
static text and only the hours and the all-day row are dimmed (0.45, or 0.7 with Increase Contrast). New event is
hidden until access is allowed. `CalendarMonthRail` is inline when wide and a popover when narrow; without
access it says "Calendar isn't connected yet" (`PermissionPrompt.Kind.notConnectedTitle`, also the Today events
tile's reason). `AgendaEventRow` (AgendaList.swift) is the event row shared with Today.

**Assistant** (`Page(.reading, scrolls: false)`). A centred chat: `AssistantTranscript` draws user and assistant
turns, source chips under each answer (`AnswerSources`: every path the turn read plus the record IDs the answer
mentions; a note chip opens the note, a record chip copies its ID), the lookups disclosure (`ToolCallsView`, which
still lists every citation whole) and a quiet per-answer More menu (`AnswerMoreMenu`) whose "Draft a note from this
answer…" appears only when the answer read a Markdown note and starts the Notes review. Answers render block
Markdown through `MarkdownBlocksView` (headings, lists, task glyphs, quotes, fenced code, rules), in the transcript and
the AI inspector; a streaming answer draws its finished lines as blocks and the line still being written inline, with
the caret. Presentation only: the text sent, kept and drafted is unchanged. While the conversation is empty,
`AssistantSuggestions` offers starter questions ("Try asking"; two in the AI inspector); choosing one only fills and
focuses the question field (`AppNavigation.assistantComposerFocus`), never sends. `AssistantComposer` is pinned at the bottom: a field that grows from 1 to 6 lines, dictation, spoken
replies, the model name, a round Ask button and the provider disclosure as one quiet line. Toolbar: New
conversation, Stop (while streaming, ⌘.) and Details, bound to `inspectorToggle(.conversationDetails)`:
`AssistantDetailsInspector` shows `AssistantRail` (This conversation, Read in this conversation, Agent runs, Where
you left off; agent runs have a Follow button, `ShortId` run ids and toned run-state badges, as on the Projects
board) and shares `navigation.assistantReveal` with the transcript. When the Assistant is not connected the
screen has no toolbar items, and Agent runs stay below the `EmptyState`.

**Settings.** Every tab is a native grouped `Form` built with `SettingsForm` (hidden scroll background,
`.contentMargins` centring a 680 pt column so the scroller stays at the window edge), `SettingsPathRow`,
`IdentityValueRow`, `SettingsNote` and `SectionFooter`. The tab picker is a centred segmented `Picker` that becomes a
pop-up menu where the six segments do not fit. `ShortcutRecordingView`, the name `RootView` forwards key events to
while recording, sits in the Keyboard form's background; the Keyboard tab's search is the shared `SearchField`.
The shared `SettingsRow` is removed.

**Capture and the command palette.** `CaptureForm(style: .sheet)` is a native sheet titled Quick Capture;
`.window` has no in-content title because its title bar says Capture. `CaptureDestinationPicker` (Save to, a
menu `Picker` over the four destinations with sentence-case names and icons; same default, same save and review
paths) is shared with Today's inline capture, which uses the destination's own prompt; Return or ⌘↩ commits, Esc cancels, and Quick Notes and
Inbox show Review… . `CommandPaletteView` is a plain `List` with plain-text shortcuts and an accent-filled selection;
`PaletteSection` holds its filtering and grouping.

**First-launch onboarding** (Features/Onboarding). `RootView` carries `.firstLaunchOnboarding()`, which presents
`OnboardingSheet` (560 pt wide, at least 440 pt tall) over the main window when `Preferences.needsOnboarding`:
`OnboardingGate` shows it only while no vault bookmark exists and `onboardingCompleted` is not true, and never while
`settings.json` exists but cannot be read (`Preferences.settingsReadable` is false: an existing install whose
settings would not be saved, so setup would return on every launch). It is decided once
when the window appears, so choosing a vault mid-setup keeps the sheet open. Four pages: welcome; vault, through
`AppModel.chooseVault` (the existing bookmark chooser), with the chosen path whole; Calendar, optional, through
`CalendarService.requestAccess`, or System Settings when access was denied or restricted; AI assistant, off, saying
what would be sent to whom, with Open AI settings and no key entry. A page indicator, Skip (Esc), Back and
Continue/Finish, the sheet's one accent action. `OnboardingActions` has no Reminders or Mail member, so setup can
never ask for them. Finish, Skip and Open AI settings record completion; closing the window mid-setup does not. An
install that already has a vault counts as set up in memory and never sees it.

## Shared components

`Shared/Components/` is native macOS styling over the same APIs the screens used before the overhaul:
- Buttons: `.buttonStyle(.secondary)` (the default bordered push button), `.primary` (bordered prominent in the
  accent, at most one per view), `.quiet` (borderless), `.danger` (prominent in the danger role) and `.text`
  (borderless accent link). They take the environment's control size, so `.controlSize(.small)` on a row, form or
  panel works; `.workspace(_, size:)` fixes one button. `SegmentedControl` is a native segmented `Picker`. Toolbar
  items take no style.
- `Panel(.card)` and `Tray` are grouped-form sections on `Theme.fill` with a separator hairline and no shadow; they
  set `\.componentGround = .grouped`, so the quiet fills of row hover, `ShortId` and `Kbd` step up. `.subpanel`
  and `.plain` are hairline-only. Prefer them over `.cardSurface()`, which still draws the raised Luuna card.
- `RecordList(.rows)` and `RecordRow` are native list rows (8 pt text inset, 6 pt vertical, inset hairlines, hover
  highlight); in a grouped section they outdent through `\.recordRowOutdent`. `RecordRowLayout` moves trailing
  badges and actions under the title when the row is narrow.
- `StatGrid` is a compact flowing strip; `StatTile(tone:)` only for a stat that reports a state. `Facts` and
  `FactRow` use right-aligned muted terms (up to 140 pt) and stack below 240 pt.
- `StatusBadge` and `Tag` are 16 pt capsules with 11 pt text. `ShortId` labels itself with its kind and carries the
  whole id as its accessibility value, with a Copy menu.
- `SearchField` is the one `NSSearchField` (Projects, Notes, Settings › Keyboard), with `focusOnAppear` (off by
  default), `focusRequest`, `onEscape` (Esc with nothing typed), `onSubmit` and `accessibilityLabel`; Esc clears the
  text. `BoxedTextField` and `fieldChrome` use `.roundedBorder`; `QuietToggleStyle` draws a native checkbox.
- `MarkdownBlocks.swift`: the `MarkdownBlock` parser and `MarkdownBlocksView`, read-only block Markdown for the Notes
  preview, Today's note preview (`webLinksOnly`) and Assistant answers. `NotePath.swift` holds `NotePath`.
- `PermissionPrompt.Kind` holds the shared permission words (`requestTitle` "Allow access…",
  `requestAccessibilityLabel`, `openSettingsTitle`, `notConnectedTitle`), and `PermissionFixButton(kind:status:request:)`
  is the one fix button; `PermissionEmptyState` uses it.
- `SectionHeading` uses the sectionTitle role. `ReasonNote` and `NextStepNote` are a mark and text with no rule, the
  next step indented under the reason; `Callout`, `Tone` and `ToneMark` are unchanged.
- Removed: `NoteSearchField` and `ProjectFilterField` (now `SearchField`), `SettingsRow`, `InfoBanner` and
  `NoteLabel`.

## Dependencies

```mermaid
flowchart TD
    App["App/ (DailyWorkspaceApp, AppModel, commands)"] --> Features
    App --> Shared
    Control["DailyControl (daily)"] --> Socket["Same-user Unix socket, fixed JSON commands"]
    Socket --> Panel["QuickPanelControlServer / QuickPanelController"]
    Panel --> Features["Features/* views and stores"]
    Features --> Stores["NoteDocument, TaskStore, CalendarService, RemindersService, OpenLoopsStore, ProjectsStore, LuunaStore, LuunaWorkStore, AssistantSession"]
    Features --> Shared["Shared/ components, theme, logging, APIKeyStore"]
    Stores --> Boundaries["SettingsPersisting, TaskPersisting, RecoveryStoring, CalendarStore, ReminderStore, APIKeyStore, AgentTransport, LuunaRuntimeReading, LuunaWorkReading, AssistantContext"]
    Stores --> Core["DailyCore"]
    Boundaries --> System["Disk, EventKit, Mail Apple Events (opt-in), Keychain, HTTPS, fixed-argv lu CLI"]
```

Rules:
- Views read stores injected as environment objects (`workspaceEnvironment(_:)` injects all of them) and call store methods. Views never touch disk, EventKit, the Keychain or the network.
- An action that spans features goes through `AppModel`: choosing a vault, opening today's note or another note, and capture. One feature never reaches into another feature's store.
- Menu items, the command palette and toolbar tooltips use `AppCommand` IDs and `KeyboardShortcutCatalog` effective bindings; disabled or rebound keys update all surfaces. The Quick Panel dispatches its configurable route/action keys only while focused, reserving fixed contextual/menu keys, and the main-window monitor resolves non-menu singles/chords without intercepting text editing.
- `DailyCore` imports Foundation only. User-facing wording belongs in the app; the one exception is `VaultError` descriptions.

## State ownership

`AppModel` is created once in `DailyWorkspaceApp` and owns:

| Store | Owns |
| --- | --- |
| `AppNavigation` | selected section, in-window Settings and its tab, Quick Capture sheet, Command Palette sheet, the window inspector (the AI conversation or a `ScreenInspector`), Notes mode, the turn the Assistant transcript should reveal, the shared unsent question and the reviewed Assistant note draft |
| `Preferences` | daily-note folder/template, caret preset, preview toggle, Assistant enablement/provider, separate model IDs, runtime limits and agent settings, recent notes, vault bookmark, first-launch setup completion, persisted shortcut overrides and transient recorder state |
| `VaultSession` | resolving the bookmark, security-scoped access, `VaultSession.State` |
| `NoteDocument` | the open note's URL, text, save state and snapshot; autosave (800 ms debounce); conflict resolution |
| `TaskStore` | `TaskList`, persistence, undo of deletes |
| `OpenLoopsStore` | Local tasks, Reminders and opt-in Mail metadata, each with its own `SourceState`; Mail never flows into Assistant tools. Native Luuna tickets are held separately by `LuunaWorkStore`. Org is not an app source. |
| `ProjectsStore` | Project hubs and app-owned hub/checkout/Luuna associations (`associations.json` only); never treats project Markdown checkboxes as tickets. |
| `LuunaStore` | Read-only CLI health, projects, project details and components; discards old connection responses, preserves last-success observations. |
| `LuunaWorkStore` | Read-only CLI board, tickets, selected ticket, project/global Home, bound-project native run list and selected detail. `LuunaRunFollower` owns the selected run's bounded event stream and stops on selection/connection changes. Run state never changes ticket status; identity and stale-response checks apply to both. |
| `AssistantSession` | append-only transcript (sealed to disk by `ConversationArchive` when saving is on) and capped tool loop with runtime limits from `assistantRuntime` (retries, tool deadlines, result budgets, offered tools), content-free run events and per-turn token usage; provider switches discard prior provider transcript; provider-specific transport/key for Anthropic or OpenRouter; optional source-scoped page focus attached only on explicit Ask; reviewed restart-record drafts |
| `FeedStore` | Feed settings (feed.json, read only), each public source's `SourceObservation`, the ranked list, read marks and saved items (feed-state.json). One refresh at a time; a failed source keeps its last good read. |
| `CalendarService` | permission status, selected day, that day's events |
| `RemindersService` | permission status, incomplete reminders |

The available content width decides when Projects folds its project list away behind the Project list toggle, when Notes starts with its note list hidden, when Calendar moves its month rail into a popover, when the Open Loops source strip stacks one source per line, and when the Settings tabs become a pop-up menu. The Assistant screen is a centred chat (`Metrics.readingWidth`) with the composer pinned at the bottom; its conversation details are shown only in the window inspector, through the toolbar's Details toggle (`ScreenInspector.conversationDetails`), never inline or in a popover. Each layout uses the same selection and source stores. Quick Panel pointer and keyboard menus share the command list and dispatch in `QuickPanelControllerMenus.swift`.

The seven sidebar screens are **Today** (Calendar, dated local tasks/Reminders, daily note), **Projects** (vault hubs and explicitly bound native Luuna work), **Open Loops** (local tasks/Reminders and opted-in Mail), **Notes** (Markdown editor, note list and search), **Calendar** (EventKit), **Assistant** (grounded read tools plus vault writes through the reviewed `VaultChanges` queue, reviewed restart drafts and user-confirmed note drafts) and **Feed** (public AI news and lessons ranked for the person, with catch-up items from the workspace's own stores); see [Screens](#screens). `QuickPanelController` is a separate reusable panel with a Quick AI Chat action that opens the shared Assistant. It has a read-only Calendar snapshot for today/next event; permission is requested only through user-initiated Settings.

`RootView` owns the window's split-view column visibility. The system sidebar toggle and View › Hide Sidebar (⌃⌘S by default, rebindable as `sidebar.toggle`, published to the menu through `focusedSceneValue`) hide the sidebar without changing `AppNavigation`; the detail column takes the freed width, and Go/⌘1…⌘7 or `G` then T/P/O/N/C/A/F still select screens. Below `Metrics.threeColumnWidth` the open inspector hides the sidebar and brings it back when it closes or the window widens; a sidebar the person shows while the inspector is open stays until the inspector closes (`SidebarFitting`). Settings replaces the current content in that same main window and is selected at the bottom of the sidebar; the toolbar's Back item, Esc outside a text field, or choosing a screen returns to it, and the app registers no separate Settings scene. The global capture binding uses Carbon hot-key registration only; recording suspends it temporarily. `AppNavigation.reviewedAssistantNote` keeps a source-cited draft in memory until the user discards it or confirms a conflict-checked save in Notes; the Assistant never owns a save sheet.

`?` toggles a right-side `AssistantInspector` in the window's inspector column on each workspace screen except Assistant (which is the conversation itself), with the toolbar's Ask AI toggle and a configurable shortcut; F1 retains the searchable Keyboard reference. The inspector always shares the window with the screen; below `Metrics.threeColumnWidth` the sidebar makes room for it. The inspector and full Assistant screen share one session and unsent question. `AssistantPageFocus` is built only when the user sends: Calendar contributes its selected day, Projects its verified selected hub slug, Notes its vault-scope-checked selected path; other pages contribute generic navigation hints. The focus block is labeled metadata rather than evidence and is never sent on navigation or opening the panel. The existing read-only tools verify claims and cite owner records; excluded vault paths and Mail do not enter this context.

`AppModel` also observes:
- midnight and time-zone changes (to re-evaluate "today")
- app activation (to check for external note changes and reload Calendar and Reminders)
- a 2-second poll for external changes to the open note
- Reduce Motion

### Durability contract

- `NoteDocument` never discards a version of a note without first writing it to the recovery folder. If that write fails, the conflict stays open.
- `NoteDocument.append` and `TaskStore.add` report success only after the data is on disk. A failure rolls the change back, so retrying cannot create duplicates. Capture relies on this, so the capture form only closes after a durable save.

## Protocol boundaries

| Protocol | Production | Test fake |
| --- | --- | --- |
| `SettingsPersisting` | `SettingsPersistence` (DailyCore) | `InMemorySettings` |
| `TaskPersisting` | `TaskPersistence` (DailyCore) | `InMemoryTaskPersistence` |
| `RecoveryStoring` | `RecoveryStore` | `FakeRecovery` |
| `CalendarStore` | `EventKitCalendarStore` | `FakeCalendarStore` |
| `ReminderStore` | `EventKitReminderStore` | `FakeReminderStore` |
| `APIKeyStore` | `KeychainAPIKeyStore` | `FakeKeyStore` |
| `AgentTransport` | `AnthropicClient` or `OpenRouterClient` (Messages-format streaming) | `FakeAgentTransport` |
| `AssistantContext` | `WorkspaceAssistantContext` (read-only over the stores and the vault) | fake contexts in tests |
| `LuunaRuntimeReading` | `LuunaCLIReader` (`health`, `projects`, `project`, `components` as fixed `lu … --json` arguments) | `FakeLuunaReader` |
| `LuunaWorkReading` | `LuunaCLIReader` (`board`, `tickets`, `show-ticket`, project/global `home`, `runs --project`, `run <id>` as fixed `lu … --json` arguments) | `FakeLuunaWorkReader` |
| `LuunaRunFollowing` | `LuunaCLIReader` (`follow <run> --after <sequence> --json` with incremental stdout) | scripted follow fakes |
| `FeedFetching` | `URLSessionFeedFetcher` (ephemeral session, `https` only, 4 MiB cap) | `FakeFeedFetcher` |
| `FeedPersisting` | `FeedPersistence` (DailyCore) | `InMemoryFeedPersistence` |
| `MailResponseSource` | fixed AppleScript over Mail metadata after opt-in (no bodies or headers) | fake Mail response source |

Production instances are wired in `AppModel.Dependencies.live`. `AppModel.Dependencies.test(...)` and fakes live in `Tests/DailyWorkspaceTests/`; the vault itself uses real temporary directories to exercise file-safety behaviour. The Luuna reader uses absolute `~/.local/bin/lu`, validated loopback origin and a Keychain token passed in the child environment, not argv. Every read sets `LUUNA_NO_AUTO_START=1`; the installed local launcher honors it by refusing stopped runtimes without starting/building them. This launcher behavior is a required deployment contract, not guaranteed by a different installation of `lu`. Unknown native JSON keys and native ticket status are retained; failures, stale observations and empty successful reads stay distinct. `LuunaRuntimeReading.swift` retains the shared protocol/connection/error declarations, not an HTTP transport; the HTTP client and Seeds/Plot project parsers are removed.

Native run reads use a 10-second, 2 MiB combined-output process-group runner; cancellation kills the process group. For a selected run, `LuunaRunFollower` consumes incremental stdout with ordered backpressure, parses complete NDJSON records, rejects foreign run/project IDs, retains at most 500 events and 2 MiB of recent input, and resumes after a broken connection using the last complete sequence. The CLI's fixed error shape classifies unauthorized and refused reads; partial data is never treated as an empty source. Assistant and Quick Panel Agents show these read-only events without sending them to Anthropic. No session start, cancel, external write or ticket-closure adapter is enabled.

## Persistence

| Data | Location |
| --- | --- |
| Notes | The user's vault, as plain Markdown, opened through a security-scoped bookmark |
| App folder | `~/.config/daily-workspace/` (`WorkspaceDirectory`), created `0700`. Always under the home folder; `$XDG_CONFIG_HOME` is not honored because Dock-launched apps don't see shell variables. |
| Settings and recent notes | `settings.json` in the app folder: pretty-printed JSON, safe to edit by hand while the app is closed. Missing keys use defaults, unknown keys are ignored, a corrupt file is moved aside, and an unreadable file is never overwritten. Shortcut overrides live here, are validated on load and never contain credentials; the transient recorder flag is not persisted. `onboardingCompleted` (Bool) records that first-launch setup ended; a missing or wrong-type value reads as false, and an install with a vault bookmark counts as set up and saves the flag with its next settings change, so launching writes nothing. On the first launch without it, the earlier UserDefaults values (`Preferences.LegacyKey`) are imported once. |
| Tasks | `tasks.json` in the app folder. A corrupt file is moved aside, never silently overwritten. On the first launch without it, `~/Library/Application Support/DailyWorkspace/tasks.json` is copied over; the original is left in place. |
| Discarded conflict versions | `recovery/` in the app folder: exact bytes, mode 0600, never replacing an earlier stash. Keep My Version passes the recovered version’s snapshot into the save; a newer disk edit keeps the editor in conflict. |
| Durable Assistant | `agent/` in the app folder (0700): `vault-changes.json` (review queue and undo text), `vault-journal.jsonl` (paths and hashes only), `conversations/*.chat` (AES-GCM sealed), `memories/`, `routines.json`. An undecodable queue or routines file is moved aside as `*.corrupt-<seconds>.json`, never overwritten. See DURABLE-AGENT.md. Vault proposals require a readable queue; routine dispatch requires a saved start timestamp. |
| Restart records | `restart-ledger.jsonl` in the app folder: append-only; a corrupt line is skipped and reported, never rewritten |
| Feed | `feed.json` in the app folder (sources, weights, interests, maximum age): read only, edited by hand; missing means the defaults. `feed-state.json`: the last good read of each source, read marks (pruned to cached items) and saved items. A corrupt state file is moved aside. |
| Project associations | `associations.json` in the app folder (hub ↔ checkouts ↔ optional Luuna project); `luuna-host.json` holds the runtime origin only |
| Keys and tokens | Keychain: `app.dailyworkspace.anthropic`, `app.dailyworkspace.openrouter` (separate Assistant API keys), `app.dailyworkspace.luuna` (Luuna runtime token), `app.dailyworkspace.agent-history` (the key that seals saved conversations); access through `Shared/APIKeyStore.swift` |
| Read, never written | `.obsidian/daily-notes.json` and the daily-note template inside the vault; Org files are external to this app and never read or written |

Live startup reads Luuna and the selected Assistant provider credential off the main actor; switching providers invalidates any pending Assistant key read. An explicit connection or key save invalidates pending results so old credentials cannot overwrite them. Tests keep synchronous in-memory key reads.

External Mail subjects/IDs are ephemeral, read only after Settings opt-in, discarded on opt-out or failed permission recheck, and never sent to Assistant tools. QuickPanel config is `quick-panel.json` under the app folder; its Unix socket and lock live under `~/Library/Caches/DailyWorkspace/` with private directory/socket permissions and same-user peer checks. The `daily` client can send only panel lifecycle/notification commands, not tools, paths or arbitrary shell commands. QuickPanel clipboard-count feedback and Kitty border tracking are opt-in; the generated app includes a SHA-256-verified VGA font registered once by `BundledFonts.vgaName`, with a font fallback outside the bundle or when registration fails. Visual parity has not been verified here.

**Authority:** On 2026-11-13 the owner approved T00 B for a reviewed append to the existing Quick Notes file or a named new `00-inbox/*.md`, and E for source-cited Assistant drafts saved through a separate user-selected, full before/after preview. `VaultNoteReview` rejects excluded paths, root targets, missing parents, stale bookmarks and changed snapshots; `NoteDocument` owns the same-file save when open. On 2026-11-26 the owner also approved Assistant vault writes, encrypted saved conversations and routines (docs/DURABLE-AGENT.md): model write tools go through `Features/Agent/VaultChanges`, which applies or queues each change by policy, conflict-checks, journals by hash and supports undo. Org is entirely outside the app; Luuna writes and run cancellation stay declined. Existing daily-note saves, local tasks, EventKit actions and app-owned restart records retain their separate contracts.

## Logging

`Log` (in `Shared/Logging/Log.swift`) has one `os.Logger` channel per category: `app`, `vault`, `notes`, `tasks`, `capture`, `calendar`, `reminders`, `assistant`, `luuna`. All use the subsystem `app.dailyworkspace.mac`. Stream them with `./scripts/build_and_run.sh --app-logs`.

Logs never contain note text, chat content or credentials. Paths are logged `.private`. Errors are logged as a public, path-free `Log.code(error)` (domain#code) plus a `.private(mask: .hash)` description, because Cocoa error messages embed file names.

## Snapshot harness

`Tests/DailyWorkspaceTests/ScreenSnapshot*.swift` renders the main window to PNG for design review. It is opt-in
(`DW_SNAPSHOT_DIR`); [TESTING.md](TESTING.md#screen-snapshots) has the commands, the scene list and what it cannot
show.
- `ScreenSnapshotTests.scenes`: one `SnapshotScene(screen:state:options:sizes:onboarding:prepare:)` per screen
  state. `prepare` puts the workspace into the state; set `navigation.screenInspector` after `go(_:)`, because a
  section change clears it. `onboarding:` draws the setup sheet open at that page over the main window
  (`SnapshotWorkspace.onboardingWindow(at:)`); only the welcome page goes through the real `RootView` hook, with
  `SnapshotOptions(onboardingCompleted: false)` (the default is true, so no other scene shows the sheet).
- `SnapshotWorkspace` (ScreenSnapshotWorkspace.swift): an `AppModel` built from fakes (`SnapshotOptions` chooses
  vault, tasks, Calendar and Reminders access, reminders, Mail rows, a connected Assistant or Luuna) over `SnapshotVault`, a disposable
  copy of `Tests/Fixtures/vault` plus realistic hubs and daily notes. `SnapshotLuuna` and `SnapshotConversation`
  (ScreenSnapshotSources.swift) supply real-shaped `lu` JSON and a scripted two-question conversation.
  `SnapshotWorkspace.mainWindow` mirrors the app's scene.
- `SnapshotRenderer` (ScreenSnapshotRenderer.swift): hosts the view in a real `NSWindow` 30,000 pt off every display
  that never becomes key or activates the app, lets it settle, and writes the window server's composite of that one
  window, with any attached sheet. Its toolbar style matches the scene (`.unified`); change both together. Frame
  sizes: `sizes` (1440×900, 860×620), `minimumSize` (760×620) and `smallestSize` (760×592, the 760×540 content
  minimum plus the unified toolbar).
- `ComponentStyleTests.testRenderComponentGallery` draws every shared component, including ones no screen state
  shows, under the same switch.
