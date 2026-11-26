import AppKit
import DailyCore
import SwiftUI

/// The main window: a native split view. The sidebar lists the six screens, then Settings and the vault line;
/// the detail column shows the current screen (or Settings) on the content surface; the AI sidebar is the
/// detail column's inspector. The window's unified toolbar carries the title, the Go to… field, the screen's
/// own actions (`screenToolbar`), Ask AI and Capture. Screens own their page column (`Page`), so scrolling
/// stays at the window edge.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var document: NoteDocument
    @EnvironmentObject private var shortcut: GlobalCaptureShortcut
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// The window content's width, for making room for the AI inspector.
    @State private var windowWidth: CGFloat = 0
    /// The sidebar was hidden to make room for the inspector, and comes back when the inspector closes.
    @State private var sidebarYielded = false
    /// The current screen's toolbar already ends with Ask AI and Capture (`screenToolbar`).
    @State private var screenDeclaresShellItems = false
    @StateObject private var keyRouter = MainWindowShortcutRouter()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebar()
                .navigationSplitViewColumnWidth(
                    min: Metrics.sidebarMinWidth, ideal: Metrics.sidebarIdealWidth, max: Metrics.sidebarMaxWidth)
        } detail: {
            detail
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
            // Showing the sidebar again (its toggle, the menu or ⌃⌘S) keeps it, inspector or not.
            if visibility != .detailOnly { sidebarYielded = false }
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

    @ToolbarContentBuilder private var shellToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            GoToField(
                keys: AppCommand.commandPalette.configuredLabel(using: preferences), pendingHint: keyRouter.pendingHint,
                width: windowWidth > 0 && windowWidth < Metrics.threeColumnWidth
                    ? Metrics.goToFieldCompactWidth : Metrics.goToFieldWidth
            ) {
                navigation.showCommandPalette = true
            }
        }
        // A screen with its own actions declares Ask AI and Capture after them (`screenToolbar`).
        if !screenDeclaresShellItems {
            ShellTrailingItems(navigation: navigation, preferences: preferences)
        }
    }

    /// Below the width that fits all three columns, the open inspector hides the sidebar (as a Mac window does
    /// when it gets too narrow); closing the inspector, or widening the window again, brings the sidebar back if
    /// it was hidden for the inspector. A sidebar the person hid stays hidden.
    private func fitColumns() {
        let inspector = inspectorPresented.wrappedValue
        let narrow = windowWidth > 0 && windowWidth < Metrics.threeColumnWidth
        if inspector, narrow, columnVisibility != .detailOnly {
            columnVisibility = .detailOnly
            sidebarYielded = true
        } else if sidebarYielded, !inspector || !narrow {
            sidebarYielded = false
            columnVisibility = .all
        }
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
            !(event.window?.firstResponder is NSTextView),
            !(event.window?.firstResponder is NSTextField),
            let stroke = ShortcutStroke(event: event)
        else {
            keyRouter.reset()
            return false
        }
        switch keyRouter.accept(
            stroke, preferences: preferences, activeSection: navigation.showingSettings ? nil : navigation.section,
            assistantPanelVisible: navigation.showingAssistantPanel && !navigation.showingSettings
        ) {
        case .unhandled: return false
        case .waiting: return true
        case .action(let id): return performShortcut(id)
        }
    }
}

/// A screen's own content in the window's inspector column (`AppNavigation.screenInspector`).
struct ScreenInspectorView: View {
    let inspector: ScreenInspector

    var body: some View {
        switch inspector {
        case .backlinks: BacklinksView()
        }
    }
}

/// The window content's width.
private struct WindowWidthKey: PreferenceKey {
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
            guard !navigation.showingSettings else { return false }
            navigation.showingAssistantPanel.toggle()
        case "quickSearch":
            CommandRunner(model: model, openWindow: openWindow).run(.searchNotes)
        case "sidebar.toggle":
            // Reached only for a two-key binding; a one-key binding is the View menu item's shortcut.
            toggleSidebar()
        case "calendar.previousWeek", "calendar.nextWeek":
            guard navigation.section == .calendar, !navigation.showingSettings,
                let date = Calendar.current.date(
                    byAdding: .day, value: id == "calendar.previousWeek" ? -7 : 7,
                    to: model.calendar.selectedDay)
            else { return false }
            model.calendar.show(day: date)
        case "assistant.stop":
            guard navigation.section == .assistant || navigation.showingAssistantPanel, !navigation.showingSettings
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
