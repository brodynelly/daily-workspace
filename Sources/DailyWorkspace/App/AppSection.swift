import DailyCore
import SwiftUI

/// Sidebar screens. Order defines the sidebar, the Go menu and the ⌘1…⌘9 shortcuts.
/// The window title is the screen's `title`; `description` says what it is for in the palette, Help and VoiceOver,
/// never as a sentence under the title.
enum AppSection: String, CaseIterable, Identifiable {
    case today, projects, openLoops, notes, calendar, assistant, feed, mail, reminders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .projects: return "Projects"
        case .openLoops: return "Open Loops"
        case .notes: return "Notes"
        case .calendar: return "Calendar"
        case .assistant: return "Assistant"
        case .feed: return "Feed"
        case .mail: return "Mail"
        case .reminders: return "Reminders"
        }
    }

    /// What the screen is for, in one sentence (palette, Help, the sidebar row's accessibility hint).
    var description: String {
        switch self {
        case .today:
            return "Today's agenda, what is due today and today's note, with capture close at hand."
        case .projects:
            return "Each project's purpose, decisions and where you left off, read from the vault."
        case .openLoops:
            return "Your local tasks, with the notes, tickets and events related to each."
        case .notes:
            return "Write in your vault's Markdown notes, and search their names and contents."
        case .calendar:
            return "Browse your week and select a day to see its events."
        case .assistant:
            return "Ask about your workspace and see the records behind each answer."
        case .feed:
            return "AI news, lessons and catch-up items ranked for your projects and interests."
        case .mail:
            return "Flagged and unread messages from Apple Mail, read only when you opt in."
        case .reminders:
            return "Your Apple Reminders, completed only in Reminders and only when you confirm."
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
        case .feed: return "newspaper"
        case .mail: return "envelope"
        case .reminders: return "checklist"
        }
    }

    /// The Open Loops sources a list screen shows, or nil for screens that are not loop lists. Open Loops lists
    /// only local tasks; Mail and Reminders each have their own screen.
    var loopAuthorities: [LoopAuthority]? {
        switch self {
        case .openLoops: return [.local]
        case .mail: return [.mail]
        case .reminders: return [.reminders]
        default: return nil
        }
    }
}

/// Window identifiers shared by scenes and the commands that open them.
enum WindowID {
    static let workspace = "workspace"
    static let capture = "capture"
    static let debugLog = "debug-log"
}

/// What the Notes screen's note list shows beside the editor: Today, Recent and Projects (`editor`), or vault search
/// results (`search`: typing in the list's search field, ⇧⌘F or the palette). The editor shows in both.
enum NotesMode: String, CaseIterable {
    case editor, search
}

/// Transient, source-cited text awaiting an explicit Notes review. No destination is model-selected.
struct AssistantNoteDraft {
    var text: String
    let paths: [String]
}

/// Screen-owned content the window's one inspector column can show instead of the AI conversation. A screen
/// never adds its own `.inspector` (a second inspector inside the detail column breaks its layout); it binds a
/// toolbar toggle to `AppNavigation.inspectorToggle(_:)`, and `ScreenInspectorView` shows the case's view. The
/// expected cases are declared here so screens need not edit the shell; each case's view lives in its feature.
enum ScreenInspector: String, CaseIterable {
    /// Notes that link to the open note (Notes: `BacklinksView`).
    case backlinks
    /// The conversation's details: its questions, what it read, agent runs and where you left off (Assistant:
    /// `AssistantDetailsInspector`).
    case conversationDetails
    /// The selected Luuna project's vault hub, where you left off, repositories and runtime facts (Projects:
    /// `ProjectContextInspector`).
    case projectContext
    /// Notes, Luuna tickets and events that share words with the selected local task (Open Loops:
    /// `LoopRelatedInspector`). Related, never a status.
    case loopContext
}

/// The window's navigation state. The active screen stays selected while Settings is open, so Back (the toolbar
/// item, or Esc) returns to it.
@MainActor
final class AppNavigation: ObservableObject {
    @Published var section: AppSection = .today {
        didSet {
            showingSettings = false
            // A screen's inspector content belongs to that screen. Navigating within the same screen (a note
            // opened from Backlinks or the Recent menu) keeps it open.
            if oldValue != section, screenInspector != nil { screenInspector = nil }
        }
    }
    @Published var showingSettings = false
    @Published var settingsTab: SettingsTab = .vault
    /// The person asked for the AI conversation in the window inspector (Ask AI, ⇧/). It shows only where Ask AI
    /// applies (`assistantInspectorShown`), and comes back on the next screen where it does. Mutually exclusive
    /// with `screenInspector`.
    @Published var showingAssistantPanel = false {
        didSet { if showingAssistantPanel, screenInspector != nil { screenInspector = nil } }
    }
    /// The window inspector shows this screen's own content. Mutually exclusive with the AI conversation.
    @Published var screenInspector: ScreenInspector? {
        didSet { if screenInspector != nil, showingAssistantPanel { showingAssistantPanel = false } }
    }
    @Published var assistantDraft = ""
    /// Bumped to move keyboard focus to the Assistant's question field (after a suggested question fills it).
    @Published var assistantComposerFocus = 0
    /// A turn the conversation details asked the Assistant transcript to scroll to.
    @Published var assistantReveal: UUID?
    @Published var notesMode: NotesMode = .editor
    /// The Projects detail's tab (Board, Expertise, Prompts, Roots); kept across navigation.
    @Published var projectTab: ProjectTab = .board
    /// The local task Open Loops has selected, for the related-context inspector.
    @Published var relatedLoop: String?
    @Published var reviewedAssistantNote: AssistantNoteDraft?
    @Published var showQuickCapture = false
    @Published var showCommandPalette = false

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { settingsTab = tab }
        showingSettings = true
    }

    /// Leaves Settings for the screen that was current when it opened (the toolbar's Back item, or Esc).
    func closeSettings() { showingSettings = false }

    /// Whether Ask AI applies here: never over Settings, and not on the Assistant screen, which is the
    /// conversation itself (the inspector would show a second copy of it beside the page).
    var askAIAvailable: Bool { !showingSettings && section != .assistant }

    /// Whether the window inspector shows the AI conversation now.
    var assistantInspectorShown: Bool { showingAssistantPanel && askAIAvailable }

    /// Whether the window's inspector column is open (AI or a screen's content). Never over Settings.
    var inspectorShown: Bool { assistantInspectorShown || (screenInspector != nil && !showingSettings) }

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
