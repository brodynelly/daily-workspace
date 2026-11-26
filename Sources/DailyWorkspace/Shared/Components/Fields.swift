import AppKit
import SwiftUI

/// A search field: the native macOS search field (`NSSearchField`), with its magnifier, placeholder, clear button,
/// focus ring and appearance. It takes focus when it appears. Typing updates `text` at once; Return calls
/// `onSubmit`. Esc clears it, as in every Mac app.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    init(_ prompt: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt
        self._text = text
        self.onSubmit = onSubmit
    }

    var body: some View {
        NativeSearchField(prompt: prompt, text: $text, onSubmit: onSubmit)
            .frame(maxWidth: .infinity)
    }
}

/// `SearchField`'s AppKit field.
private struct NativeSearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let onSubmit: () -> Void

    @Environment(\.controlSize) private var controlSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FocusOnAppearSearchField {
        let field = FocusOnAppearSearchField()
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.lineBreakMode = .byTruncatingTail
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: FocusOnAppearSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if field.placeholderString != prompt {
            field.placeholderString = prompt
            field.setAccessibilityLabel(prompt)
        }
        let size = Self.nativeSize(controlSize)
        if field.controlSize != size {
            field.controlSize = size
            field.font = .systemFont(ofSize: NSFont.systemFontSize(for: size))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: FocusOnAppearSearchField, context: Context)
        -> CGSize?
    {
        CGSize(width: proposal.width ?? Metrics.goToFieldWidth, height: field.fittingSize.height)
    }

    static func nativeSize(_ size: ControlSize) -> NSControl.ControlSize {
        switch size {
        case .mini: return .mini
        case .small: return .small
        case .large: return .large
        default: return .regular
        }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: NativeSearchField

        init(_ parent: NativeSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            update(field.stringValue)
        }

        /// The clear button and Esc empty the field through the action, not a text change.
        @objc func searched(_ sender: NSSearchField) { update(sender.stringValue) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.onSubmit()
            return true
        }

        private func update(_ value: String) {
            if parent.text != value { parent.text = value }
        }
    }
}

/// A search field that becomes first responder once, when it first joins a window.
final class FocusOnAppearSearchField: NSSearchField {
    private var focusedOnce = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !focusedOnce, let window else { return }
        focusedOnce = true
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            window.makeFirstResponder(self)
        }
    }
}

/// An on/off control that applies at once beside content (Show done, Due today): the native checkbox. Never
/// the accent as a call to action: it is a view choice, and its state reads from the box, not a colour.
struct QuietToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.checkbox)
            .labelStyle(.titleOnly)
            .font(TextRole.body.font)
            .fixedSize()
    }
}

extension ToggleStyle where Self == QuietToggleStyle {
    static var quiet: QuietToggleStyle { QuietToggleStyle() }
}
