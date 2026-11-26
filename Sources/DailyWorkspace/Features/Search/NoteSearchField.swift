import AppKit
import SwiftUI

/// The native search field (`NSSearchField`) at the top of the note browser: the system's look, cancel button
/// and Esc handling. Esc clears the text first; with nothing typed it calls `onEscape`. Return calls `onSubmit`.
/// Changing `focusRequest` moves keyboard focus into the field (⇧⌘F).
struct NoteSearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    var focusRequest = 0
    var onEscape: () -> Void = {}
    var onSubmit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.stringValue = text
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.focusRingType = .default
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(prompt)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if field.placeholderString != prompt { field.placeholderString = prompt }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: NoteSearchField
        var focusRequest: Int

        init(_ parent: NoteSearchField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            sync(field)
        }

        /// The cancel button and Esc clear the text through the action, not a text change.
        @objc func searchChanged(_ sender: NSSearchField) { sync(sender) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)) where textView.string.isEmpty:
                parent.onEscape()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            default:
                return false
            }
        }

        private func sync(_ field: NSSearchField) {
            if parent.text != field.stringValue { parent.text = field.stringValue }
        }
    }
}
