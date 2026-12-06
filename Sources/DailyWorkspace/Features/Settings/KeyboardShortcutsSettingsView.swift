import AppKit
import DailyCore
import SwiftUI

/// Searchable shortcut reference and focused key-event recorder, embedded in the workspace Settings tab.
struct KeyboardShortcutsSettingsView: View {
    @EnvironmentObject private var preferences: Preferences
    @State private var query = ""
    @State private var capturingID: String?
    @State private var firstStroke: ShortcutStroke?
    @State private var message: String?

    var body: some View {
        let groups = Self.groups.map { (title: $0, rows: Self.rows(in: $0, matching: query, preferences: preferences)) }
        SettingsForm {
            Section {
                HStack(spacing: Space.s2) {
                    SearchField("Search shortcuts", text: $query, accessibilityLabel: "Search keyboard shortcuts")
                    Button("Reset all", action: resetAll)
                        .buttonStyle(.soft)
                        .disabled(preferences.shortcutOverrides.isEmpty)
                        .accessibilityLabel("Reset all keyboard shortcuts to defaults")
                }
                if let message {
                    Text(message)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            } footer: {
                SectionFooter(
                    "Click Rebind, then press a key. Press a second key for a sequence, or Save one key. "
                        + "Escape cancels. Single-letter shortcuts work only outside text editing.")
            }
            ForEach(groups.filter { !$0.rows.isEmpty }, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.rows) { definition in
                        row(definition)
                        if capturingID == definition.id { recordingRow(definition) }
                    }
                }
            }
            if groups.allSatisfy(\.rows.isEmpty) {
                Section {
                    SettingsNote("No shortcut matches \u{201C}\(query)\u{201D}.", systemImage: "magnifyingglass")
                }
            }
        }
        .background {
            if capturingID != nil {
                ShortcutEventCapture(active: true, onEvent: receive)
                    .frame(width: 1, height: 1)
                    .accessibilityLabel("Recording keyboard shortcut")
            }
        }
        .onDisappear { cancel() }
    }

    /// The shortcut groups, in the order Settings lists them.
    static let groups = ["Navigation", "Actions", "Calendar", "Assistant", "Global", "Quick Panel"]

    /// The shortcuts in `group` whose title, group, id or current keys contain `query` (all of them when it is
    /// empty).
    static func rows(in group: String, matching query: String, preferences: Preferences)
        -> [KeyboardShortcutDefinition]
    {
        KeyboardShortcutCatalog.definitions.filter {
            $0.group == group
                && (query.isEmpty
                    || "\($0.title) \($0.group) \($0.id) \(KeyboardShortcutCatalog.label(for: $0.id, preferences: preferences))"
                        .localizedCaseInsensitiveContains(query))
        }
    }

    /// A binding's keys as menus write them, the strokes of a sequence joined by "then".
    static func keysText(_ binding: ShortcutBinding) -> String {
        binding.strokes.map { KeyboardShortcutCatalog.label(for: ShortcutBinding($0)) }.joined(separator: " then ")
    }

    private func row(_ definition: KeyboardShortcutDefinition) -> some View {
        let current = KeyboardShortcutCatalog.binding(for: definition.id, preferences: preferences)
        let recording = capturingID == definition.id
        return LabeledContent {
            HStack(spacing: Space.s2) {
                Group {
                    if let current {
                        keycaps(current)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(
                                "Shortcut \(KeyboardShortcutCatalog.label(for: definition.id, preferences: preferences))"
                            )
                    } else {
                        Text("Not set")
                            .textRole(.caption, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                .padding(.trailing, Space.s2)
                Button(recording ? "Cancel" : "Rebind") {
                    if recording {
                        cancel()
                    } else {
                        preferences.isRecordingShortcut = true
                        capturingID = definition.id
                        firstStroke = nil
                        message = nil
                    }
                }
                .buttonStyle(.workspace(.soft, size: .small))
                .accessibilityLabel("\(recording ? "Cancel recording" : "Rebind") \(definition.title)")
                Button("Clear") { apply(nil, to: definition.id) }
                    .buttonStyle(.workspace(.quiet, size: .small))
                    .disabled(current == nil)
                    .accessibilityLabel("Clear \(definition.title) shortcut")
                Button("Reset") { reset(definition.id) }
                    .buttonStyle(.workspace(.quiet, size: .small))
                    .disabled(preferences.shortcutOverrides[definition.id] == nil)
                    .accessibilityLabel("Reset \(definition.title) shortcut to default")
            }
            .fixedSize()
        } label: {
            Text(definition.title)
        }
        .accessibilityElement(children: .contain)
    }

    /// While a shortcut records: what to press next, and "Save one key" once the first key is in.
    private func recordingRow(_ definition: KeyboardShortcutDefinition) -> some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "record.circle").foregroundStyle(Theme.danger).accessibilityHidden(true)
            Text(
                firstStroke.map {
                    "First key: \(KeyboardShortcutCatalog.label(for: ShortcutBinding($0))). "
                        + "Press a second key or save one key."
                } ?? "Press the first key for \(definition.title). Escape cancels."
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            if let firstStroke {
                Button("Save one key") { apply(ShortcutBinding(firstStroke), to: definition.id) }
                    .buttonStyle(.workspace(.primary, size: .small))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func keycaps(_ binding: ShortcutBinding) -> some View {
        HStack(spacing: Space.s1) {
            ForEach(Array(binding.strokes.enumerated()), id: \.offset) { index, stroke in
                if index > 0 {
                    Text("then")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                Kbd(KeyboardShortcutCatalog.label(for: ShortcutBinding(stroke)))
            }
        }
    }

    private func receive(_ event: NSEvent) {
        guard let id = capturingID else { return }
        if event.keyCode == 53 {
            cancel()
            return
        }
        guard !event.isARepeat, let stroke = ShortcutStroke(event: event) else { return }
        if let firstStroke {
            apply(ShortcutBinding(firstStroke, stroke), to: id)
        } else {
            firstStroke = stroke
            message = nil
        }
    }

    private func apply(_ binding: ShortcutBinding?, to id: String) {
        switch KeyboardShortcutCatalog.set(binding, for: id, preferences: preferences) {
        case .success:
            message = binding.map { "Saved \(KeyboardShortcutCatalog.label(for: $0))." } ?? "Shortcut cleared."
            cancel(keepMessage: true)
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func reset(_ id: String) {
        switch KeyboardShortcutCatalog.reset(for: id, preferences: preferences) {
        case .success:
            message = "Shortcut reset to default."
            cancel(keepMessage: true)
        case .failure(let error): message = error.localizedDescription
        }
    }

    private func resetAll() {
        KeyboardShortcutCatalog.resetAll(preferences: preferences)
        message = "All shortcuts reset to defaults."
        cancel(keepMessage: true)
    }

    private func cancel(keepMessage: Bool = false) {
        capturingID = nil
        preferences.isRecordingShortcut = false
        firstStroke = nil
        if !keepMessage { message = nil }
    }
}

/// An NSView first responder records real keystrokes (including command equivalents), never typed text.
private struct ShortcutEventCapture: NSViewRepresentable {
    let active: Bool
    let onEvent: (NSEvent) -> Void

    func makeNSView(context: Context) -> ShortcutRecordingView {
        let view = ShortcutRecordingView()
        view.onEvent = onEvent
        return view
    }

    func updateNSView(_ view: ShortcutRecordingView, context: Context) {
        view.onEvent = onEvent
        view.active = active
        view.focusIfNeeded()
    }

}

/// Main-window dispatch must pass through keystrokes while this recorder is first responder.
final class ShortcutRecordingView: NSView {
    var onEvent: ((NSEvent) -> Void)?
    var active = false
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded()
    }

    func focusIfNeeded() {
        guard active, let window, window.firstResponder !== self else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) { onEvent?(event) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onEvent?(event)
        return true
    }
}
