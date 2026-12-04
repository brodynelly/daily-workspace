import Combine
import DailyCore
import Foundation

/// Resolves configurable, non-menu workspace shortcuts. Menu and button shortcuts keep native macOS handling.
@MainActor
final class MainWindowShortcutRouter: ObservableObject {
    enum Outcome: Equatable {
        case unhandled
        case waiting
        case action(String)
    }

    @Published private(set) var pendingHint: String?
    private var first: ShortcutStroke?
    private var deadline: TimeInterval = 0
    private var timeoutTask: Task<Void, Never>?
    private static let chordTimeout: TimeInterval = 1.5
    private static let actionIDs =
        AppCommand.paletteCommands.map(\.id) + [
            AppCommand.commandPalette.id, "quickSearch", "keyboardHelp", "assistant.panel", "sidebar.toggle",
            "calendar.previousWeek", "calendar.nextWeek", "assistant.stop",
        ] + AppSection.allCases.map { "goChord.\($0.rawValue)" }

    func reset() {
        first = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        deadline = 0
        pendingHint = nil
    }

    /// Shortcuts the router handles even when they have a menu-style (one-stroke) binding, because no menu item
    /// carries them: the toolbar buttons that show Previous/Next week and Stop fold into a More menu in a narrow
    /// window, so the router keeps them working whatever the toolbar shows.
    static let routedSingleKeyIDs: Set<String> = [
        "quickSearch", "keyboardHelp", "assistant.panel", "assistant.stop", "calendar.previousWeek",
        "calendar.nextWeek",
    ]
    /// Shortcuts that also work while a text field or editor has focus (the Assistant's composer), when bound to a
    /// ⌘ or ⌃ key, as a toolbar button's key equivalent would. Everything else is left to the text.
    static let whileTypingIDs: Set<String> = ["assistant.stop"]

    /// - Parameter textInputFocused: a text field or text view has keyboard focus. Only `whileTypingIDs` bound to
    ///   one ⌘ or ⌃ key are handled then, and a waiting two-key shortcut is dropped.
    func accept(
        _ stroke: ShortcutStroke, preferences: Preferences, activeSection: AppSection? = nil,
        assistantPanelVisible: Bool = false, textInputFocused: Bool = false,
        at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Outcome {
        if textInputFocused {
            return acceptWhileTyping(
                stroke, preferences: preferences, section: activeSection, assistantPanelVisible: assistantPanelVisible)
        }
        if let first, now <= deadline {
            for id in Self.actionIDs {
                guard
                    let binding = activeBinding(
                        for: id, preferences: preferences, section: activeSection,
                        assistantPanelVisible: assistantPanelVisible),
                    binding.strokes.count == 2, binding.strokes[0] == first,
                    binding.strokes[1] == stroke
                else { continue }
                reset()
                return .action(id)
            }
        }
        reset()
        let followers: [(id: String, next: ShortcutStroke)] = Self.actionIDs.compactMap { id in
            guard
                let binding = activeBinding(
                    for: id, preferences: preferences, section: activeSection,
                    assistantPanelVisible: assistantPanelVisible),
                binding.strokes.count == 2, binding.strokes[0] == stroke
            else { return nil }
            return (id, binding.strokes[1])
        }
        if !followers.isEmpty {
            first = stroke
            deadline = now + Self.chordTimeout
            pendingHint = Self.hint(for: followers)
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.chordTimeout))
                guard !Task.isCancelled else { return }
                self?.reset()
            }
            return .waiting
        }
        for id in Self.actionIDs {
            guard
                let binding = activeBinding(
                    for: id, preferences: preferences, section: activeSection,
                    assistantPanelVisible: assistantPanelVisible),
                binding.strokes.count == 1, binding.strokes[0] == stroke,
                binding.menuShortcut == nil || Self.routedSingleKeyIDs.contains(id)
            else { continue }
            return .action(id)
        }
        return .unhandled
    }

    /// What the window shows while a two-key shortcut waits: the keys that can follow, in words, so the waiting
    /// state is never carried by colour alone ("Go to: T P O N C A F" after G).
    static func hint(for followers: [(id: String, next: ShortcutStroke)]) -> String {
        var seen = Set<ShortcutStroke>()
        let keys = followers.compactMap { follower in
            seen.insert(follower.next).inserted
                ? KeyboardShortcutCatalog.label(for: ShortcutBinding(follower.next)) : nil
        }
        let prefix = followers.allSatisfy { $0.id.hasPrefix("goChord.") } ? "Go to" : "Next key"
        return "\(prefix): \(keys.joined(separator: " "))"
    }

    /// While text has focus: a waiting two-key shortcut is dropped, and only `whileTypingIDs` bound to one ⌘ or ⌃
    /// key are handled, so typing (letters, arrows, ⌘← in a line) always stays with the text.
    private func acceptWhileTyping(
        _ stroke: ShortcutStroke, preferences: Preferences, section: AppSection?, assistantPanelVisible: Bool
    ) -> Outcome {
        reset()
        guard !stroke.modifiers.isDisjoint(with: [.command, .control]) else { return .unhandled }
        for id in Self.whileTypingIDs.sorted() {
            guard
                let binding = activeBinding(
                    for: id, preferences: preferences, section: section, assistantPanelVisible: assistantPanelVisible),
                binding.strokes == [stroke]
            else { continue }
            return .action(id)
        }
        return .unhandled
    }

    private func activeBinding(
        for id: String, preferences: Preferences, section: AppSection?, assistantPanelVisible: Bool
    ) -> ShortcutBinding? {
        switch KeyboardShortcutCatalog.context(for: id) {
        case .calendar where section != .calendar: return nil
        case .assistant where section != .assistant && !assistantPanelVisible: return nil
        default: return KeyboardShortcutCatalog.binding(for: id, preferences: preferences)
        }
    }

}
