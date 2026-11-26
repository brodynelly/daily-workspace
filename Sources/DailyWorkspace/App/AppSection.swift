import SwiftUI

/// Sidebar screens. Order defines the sidebar, the Go menu and the ⌘1…⌘6 shortcuts.
/// The window title is the screen's `title`; `description` says what it is for in the palette, Help and VoiceOver,
/// never as a sentence under the title.
enum AppSection: String, CaseIterable, Identifiable {
    case today, projects, openLoops, notes, calendar, assistant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .projects: return "Projects"
        case .openLoops: return "Open Loops"
        case .notes: return "Notes"
        case .calendar: return "Calendar"
        case .assistant: return "Assistant"
        }
    }

    /// What the screen is for, in one sentence (palette, Help, the sidebar row's accessibility hint).
    var description: String {
        switch self {
        case .today:
            return "Today's agenda, what is due today and today's note, with capture close at hand."
        case .projects:
            return "Each project's purpose, decisions and latest restart record, read from the vault."
        case .openLoops:
            return "Review tasks, reminders and mail from your connected sources."
        case .notes:
            return "Write in your vault's Markdown notes, and search their names and contents."
        case .calendar:
            return "Browse your week and select a day to see its events."
        case .assistant:
            return "Ask about your workspace and see the records behind each answer."
        }
    }

    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .projects: return "folder"
        case .openLoops: return "circle.dashed"
        case .notes: return "doc.text"
        case .calendar: return "calendar"
        case .assistant: return "bubble.left.and.bubble.right"
        }
    }

}

/// Window identifiers shared by scenes and the commands that open them.
enum WindowID {
    static let workspace = "workspace"
    static let capture = "capture"
}

/// What the Notes screen shows: the open note, or vault search.
enum NotesMode: String, CaseIterable {
    case editor, search

    var title: String {
        switch self {
        case .editor: return "Editor"
        case .search: return "Search"
        }
    }
}

/// Transient, source-cited text awaiting an explicit Notes review. No destination is model-selected.
struct AssistantNoteDraft {
    var text: String
    let paths: [String]
}

/// Screen-owned content the window's one inspector column can show instead of the AI conversation. A screen
/// never adds its own `.inspector` (a second inspector inside the detail column breaks its layout); it adds a
/// case here, its view in `ScreenInspectorView`, and a toolbar toggle bound to `inspectorToggle(_:)`.
enum ScreenInspector: String, CaseIterable {
    /// Notes that link to the open note (Notes).
    case backlinks
}

/// The active screen stays selected while Settings is open so Back returns to it.
@MainActor
final class AppNavigation: ObservableObject {
    @Published var section: AppSection = .today {
        didSet {
            showingSettings = false
            // A screen's inspector content belongs to that screen.
            if screenInspector != nil { screenInspector = nil }
        }
    }
    @Published var showingSettings = false
    @Published var settingsTab: SettingsTab = .vault
    /// The window inspector shows the AI conversation. Mutually exclusive with `screenInspector`.
    @Published var showingAssistantPanel = false {
        didSet { if showingAssistantPanel, screenInspector != nil { screenInspector = nil } }
    }
    /// The window inspector shows this screen's own content. Mutually exclusive with the AI conversation.
    @Published var screenInspector: ScreenInspector? {
        didSet { if screenInspector != nil, showingAssistantPanel { showingAssistantPanel = false } }
    }
    @Published var assistantDraft = ""
    @Published var notesMode: NotesMode = .editor
    @Published var reviewedAssistantNote: AssistantNoteDraft?
    @Published var showQuickCapture = false
    @Published var showCommandPalette = false

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { settingsTab = tab }
        showingSettings = true
    }

    func closeSettings() { showingSettings = false }

    /// Whether the window's inspector column is open (AI or a screen's content). Never over Settings.
    var inspectorShown: Bool { (showingAssistantPanel || screenInspector != nil) && !showingSettings }

    /// Closes the inspector column, whatever it shows.
    func closeInspector() {
        showingAssistantPanel = false
        screenInspector = nil
    }

    /// A toolbar toggle for one screen inspector: on shows it in the window's inspector column (replacing the AI
    /// conversation), off closes it.
    func inspectorToggle(_ inspector: ScreenInspector) -> Binding<Bool> {
        Binding {
            self.screenInspector == inspector && !self.showingSettings
        } set: { shown in
            if shown {
                self.screenInspector = inspector
            } else if self.screenInspector == inspector {
                self.screenInspector = nil
            }
        }
    }
}
