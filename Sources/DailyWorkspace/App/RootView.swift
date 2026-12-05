import AppKit
import DailyCore
import SwiftUI

/// The main window: a native split view. The sidebar is the Playground rail (the nine screens, then Settings and
/// the vault capsule); the detail column shows the current screen (or Settings) on the lavender page; the AI
/// sidebar is the detail column's inspector. The window's unified toolbar carries the title, the Go to… field,
/// the screen's own actions (`screenToolbar`), Ask AI and Capture, and gives way in a narrow window (`ToolbarFit`).
/// Screens own their page column (`Page`), so scrolling stays at the window edge.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var document: NoteDocument
    @EnvironmentObject private var shortcut: GlobalCaptureShortcut
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// The window content's width, for making room for the AI inspector and fitting the toolbar.
    @State private var windowWidth: CGFloat = 0
    /// The sidebar column's width (the person can drag it), for fitting the toolbar.
    @State private var sidebarWidth = Metrics.sidebarIdealWidth
    /// Whether the sidebar is hidden to make room for the inspector, or kept because the person showed it.
    @State private var sidebarFitting = SidebarFitting()
    /// A column visibility `fitColumns` set itself, so the change handler does not take it for the person's.
    @State private var fittedVisibility: NavigationSplitViewVisibility?
    /// The current screen's toolbar already ends with Ask AI and Capture (`screenToolbar`).
    @State private var screenDeclaresShellItems = false
    @StateObject private var keyRouter = MainWindowShortcutRouter()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebar()
                .navigationSplitViewColumnWidth(
                    min: Metrics.sidebarMinWidth, ideal: Metrics.sidebarIdealWidth, max: Metrics.sidebarMaxWidth
                )
                .background {
                    GeometryReader { Color.clear.preference(key: SidebarWidthKey.self, value: $0.size.width) }
                }
                .onPreferenceChange(SidebarWidthKey.self) { width in
                    if width > 0 { sidebarWidth = width }
                }
        } detail: {
            detail
                .environment(\.toolbarFit, toolbarFit)
                .onPreferenceChange(ScreenDeclaresShellItemsKey.self) { screenDeclaresShellItems = $0 }
                .toolbar { shellToolbar }
                .inspector(isPresented: inspectorPresented) {
                    InspectorColumn { inspectorContent }
                        .inspectorColumnWidth(
                            min: Metrics.inspectorMinWidth, ideal: Metrics.inspectorIdealWidth,
                            max: Metrics.inspectorMaxWidth)
                }
        }
        .background {
            MainWindowKeyboardMonitor(handle: handleShortcut)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
        }
        .background {
            GeometryReader { Color.clear.preference(key: WindowWidthKey.self, value: $0.size.width) }
        }
        .onPreferenceChange(WindowWidthKey.self) { width in
            windowWidth = width
            fitColumns()
        }
        .onChange(of: inspectorPresented.wrappedValue) { _, _ in fitColumns() }
        .onChange(of: columnVisibility) { _, visibility in
            if visibility == fittedVisibility {
                fittedVisibility = nil
                return
            }
            // The person's own choice (the toolbar toggle, View › Show Sidebar or ⌃⌘S) wins over fitting.
            fittedVisibility = nil
            sidebarFitting.personChose(visibility, inspector: inspectorPresented.wrappedValue)
        }
        .tint(Theme.accent)
        .focusedSceneValue(
            \.sidebarToggle, SidebarToggleAction(isVisible: columnVisibility != .detailOnly, toggle: toggleSidebar)
        )
        .onAppear {
            shortcut.onCapture = { CommandRunner(model: model, openWindow: openWindow).run(.captureWindow) }
            refreshGlobalCapture()
        }
        .onChange(of: preferences.shortcutOverrides) { _, _ in refreshGlobalCapture() }
        .onChange(of: preferences.isRecordingShortcut) { _, _ in refreshGlobalCapture() }
        .onChange(of: navigation.section) { _, _ in keyRouter.reset() }
        .onChange(of: navigation.showingSettings) { _, _ in keyRouter.reset() }
        .onDisappear { document.saveNow() }
        .sheet(isPresented: $navigation.showCommandPalette) { CommandPaletteView() }
        .sheet(isPresented: $navigation.showQuickCapture) { CaptureForm(style: .sheet) }
        .firstLaunchOnboarding()
    }

    /// The current screen, or Settings in its place (choosing a screen in the sidebar returns to it).
    private var detail: some View {
        Group {
            if navigation.showingSettings { SettingsView() } else { screen }
        }
        .id(navigation.showingSettings ? "settings" : navigation.section.rawValue)
        .viewEntrance()
        // Exactly the space the column offers (both bounds given): a screen whose content reports more height
        // than the window (an editor) is cut at the column's edge instead of growing the whole split view.
        .frame(
            minWidth: Metrics.detailMinWidth, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
            alignment: .topLeading
        )
        .clipped()
        .foregroundStyle(Theme.inkBody)
        .background(Theme.surface)
    }

    @ViewBuilder private var screen: some View {
        switch navigation.section {
        case .today: TodayView()
        case .projects: ProjectsView()
        case .openLoops: OpenLoopsView()
        case .notes: NotesView()
        case .calendar: CalendarView()
        case .assistant: AssistantView()
        case .feed: FeedView()
        case .mail: OpenLoopsView(screen: .mail)
        case .reminders: OpenLoopsView(screen: .reminders)
        }
    }

    /// The window's one inspector column, shown over screens and never over Settings: the AI conversation (the
    /// Ask AI toggle and ⇧/) or the current screen's own content (its toolbar toggle).
    private var inspectorPresented: Binding<Bool> {
        Binding {
            navigation.inspectorShown
        } set: { shown in
            if !shown { navigation.closeInspector() }
        }
    }

    @ViewBuilder private var inspectorContent: some View {
        if let inspector = navigation.screenInspector {
            ScreenInspectorView(inspector: inspector)
        } else {
            AssistantInspector()
        }
    }

    // MARK: Toolbar

    /// The room the toolbar has right now: the window width less the sidebar (or the traffic lights and the
    /// sidebar toggle while it is hidden).
    private var toolbarFit: ToolbarFit {
        ToolbarFit(windowWidth: windowWidth, sidebarWidth: columnVisibility == .detailOnly ? nil : sidebarWidth)
    }

    @ToolbarContentBuilder private var shellToolbar: some ToolbarContent {
        if navigation.showingSettings {
            // Settings replaces the screen; Back (or Esc) returns to it, even with the sidebar hidden.
            ToolbarItem(placement: .navigation) {
                Button {
                    navigation.closeSettings()
                } label: {
                    Label("Back to \(navigation.section.title)", systemImage: "chevron.backward")
                }
                .help("Back to \(navigation.section.title) (Esc)")
            }
        }
        ToolbarItem(placement: .principal) {
            GoToField(
                keys: AppCommand.commandPalette.configuredLabel(using: preferences), pendingHint: keyRouter.pendingHint,
                fit: toolbarFit
            ) {
                navigation.showCommandPalette = true
            }
        }
        // Every screen declares Ask AI and Capture after its own actions (`screenToolbar`); this copy is only for
        // a screen that does not.
        if !screenDeclaresShellItems {
            ShellTrailingItems(navigation: navigation, preferences: preferences)
        }
    }

    /// Fits the columns to the window: below `Metrics.threeColumnWidth` the open inspector hides the sidebar,
    /// unless the person showed it (`SidebarFitting`).
    private func fitColumns() {
        let narrow = windowWidth > 0 && windowWidth < Metrics.threeColumnWidth
        guard
            let fitted = sidebarFitting.fit(
                columnVisibility, inspector: inspectorPresented.wrappedValue, narrow: narrow),
            fitted != columnVisibility
        else { return }
        fittedVisibility = fitted
        columnVisibility = fitted
    }

    private func toggleSidebar() {
        withAnimation(Motion.entrance(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }

    private func refreshGlobalCapture() {
        shortcut.register(
            binding: preferences.isRecordingShortcut
                ? nil : KeyboardShortcutCatalog.binding(for: "globalCapture", preferences: preferences))
    }

    private func handleShortcut(_ event: NSEvent) -> Bool {
        if preferences.isRecordingShortcut {
            if let recorder = event.window?.firstResponder as? ShortcutRecordingView {
                recorder.keyDown(with: event)
                return true
            }
            return false
        }
        guard !event.isARepeat, !navigation.showCommandPalette, !navigation.showQuickCapture,
            let stroke = ShortcutStroke(event: event)
        else {
            keyRouter.reset()
            return false
        }
        // While text has focus only a few ⌘/⌃ shortcuts are routed (Stop); typing is never taken.
        let typing = event.window?.firstResponder is NSTextView || event.window?.firstResponder is NSTextField
        // Esc leaves Settings (outside text fields, so it never discards what is being typed).
        if !typing, navigation.showingSettings, event.keyCode == Self.escapeKeyCode, stroke.modifiers.isEmpty,
            keyRouter.pendingHint == nil
        {
            navigation.closeSettings()
            return true
        }
        switch keyRouter.accept(
            stroke, preferences: preferences, activeSection: navigation.showingSettings ? nil : navigation.section,
            assistantPanelVisible: navigation.assistantInspectorShown, textInputFocused: typing
        ) {
        case .unhandled: return false
        case .waiting: return true
        case .action(let id): return performShortcut(id)
        }
    }

    private static let escapeKeyCode: UInt16 = 53
}

/// A screen's own content in the window's inspector column (`AppNavigation.screenInspector`). Each case's view
/// lives in its feature folder.
struct ScreenInspectorView: View {
    let inspector: ScreenInspector

    var body: some View {
        switch inspector {
        case .backlinks: BacklinksView()
        case .conversationDetails: AssistantDetailsInspector()
        case .projectContext: ProjectContextInspector()
        case .loopContext: LoopRelatedInspector()
        }
    }
}

/// The window content's width.
private struct WindowWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The sidebar column's width.
private struct SidebarWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// An inspector's content laid out at exactly the column's size. Wrapping text and text editors otherwise ask
/// the split view for a width that depends on their own height, and the column never settles (nothing draws).
/// The column keeps its min/ideal/max widths and stays resizable.
struct InspectorColumn<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        GeometryReader { geometry in
            content.frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

extension RootView {

    private func performShortcut(_ id: String) -> Bool {
        switch id {
        case "keyboardHelp":
            navigation.showSettings(tab: .keyboard)
        case "assistant.panel":
            // Not over Settings, and not on the Assistant screen, which is the conversation itself.
            guard navigation.askAIAvailable else { return false }
            navigation.showingAssistantPanel.toggle()
        case "quickSearch":
            CommandRunner(model: model, openWindow: openWindow).run(.searchNotes)
        case "sidebar.toggle":
            // Reached only for a two-key binding; a one-key binding is the View menu item's shortcut.
            toggleSidebar()
        case "calendar.previousWeek", "calendar.nextWeek":
            // The same move as the toolbar's week buttons, which a narrow window folds into More.
            guard navigation.section == .calendar, !navigation.showingSettings,
                let date = Calendar.current.date(
                    byAdding: .day, value: id == "calendar.previousWeek" ? -7 : 7,
                    to: model.calendar.selectedDay)
            else { return false }
            model.calendar.show(day: date)
        case "assistant.stop":
            // Only while an answer runs (as the Stop buttons, which exist only then); otherwise the key goes on.
            guard navigation.section == .assistant || navigation.assistantInspectorShown, !navigation.showingSettings,
                model.assistant.isStreaming
            else {
                return false
            }
            model.assistant.stop()
        default:
            return runNavigationShortcut(id)
        }
        return true
    }

    private func runNavigationShortcut(_ id: String) -> Bool {
        if id.hasPrefix("goChord."),
            let section = AppSection(rawValue: String(id.dropFirst("goChord.".count)))
        {
            navigation.section = section
            return true
        }
        let command: AppCommand?
        if id == AppCommand.commandPalette.id {
            command = .commandPalette
        } else {
            command = AppCommand.paletteCommands.first(where: { $0.id == id })
        }
        guard let command else { return false }
        let runner = CommandRunner(model: model, openWindow: openWindow)
        guard runner.isEnabled(command) else { return false }
        runner.run(command)
        return true
    }
}
