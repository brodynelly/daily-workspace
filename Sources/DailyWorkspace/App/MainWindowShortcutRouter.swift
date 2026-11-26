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

    func accept(
        _ stroke: ShortcutStroke, preferences: Preferences, activeSection: AppSection? = nil,
        assistantPanelVisible: Bool = false, at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Outcome {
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
                binding.menuShortcut == nil || id == "quickSearch" || id == "keyboardHelp"
                    || id == "assistant.panel" || id == "assistant.stop"
            else { continue }
            return .action(id)
        }
        return .unhandled
    }

    /// What the window shows while a two-key shortcut waits: the keys that can follow, in words, so the waiting
    /// state is never carried by colour alone ("Go to: T P O N C A" after G).
    static func hint(for followers: [(id: String, next: ShortcutStroke)]) -> String {
        var seen = Set<ShortcutStroke>()
        let keys = followers.compactMap { follower in
            seen.insert(follower.next).inserted
                ? KeyboardShortcutCatalog.label(for: ShortcutBinding(follower.next)) : nil
        }
        let prefix = followers.allSatisfy { $0.id.hasPrefix("goChord.") } ? "Go to" : "Next key"
        return "\(prefix): \(keys.joined(separator: " "))"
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
