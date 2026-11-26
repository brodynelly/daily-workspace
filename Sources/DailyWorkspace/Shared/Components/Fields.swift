import AppKit
import SwiftUI

/// The one search field: the native macOS search field (`NSSearchField`), with its magnifier, placeholder, clear
/// button, focus ring and appearance, at the environment's control size. Used by Projects, Notes and Settings ›
/// Keyboard.
///
/// - Typing updates `text` at once; Return calls `onSubmit`.
/// - Esc clears the text, as in every Mac app; with nothing typed it calls `onEscape` (Notes leaves search).
/// - It takes keyboard focus only when asked: once when it appears (`focusOnAppear`), or each time
///   `focusRequest` changes (⇧⌘F in Notes).
/// - `accessibilityLabel` names the field for VoiceOver when the prompt alone is too short.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var accessibilityLabel: String?
    var focusOnAppear = false
    var focusRequest = 0
    var onEscape: (() -> Void)?
    var onSubmit: () -> Void = {}

    init(
        _ prompt: String, text: Binding<String>, accessibilityLabel: String? = nil, focusOnAppear: Bool = false,
        focusRequest: Int = 0, onEscape: (() -> Void)? = nil, onSubmit: @escaping () -> Void = {}
    ) {
        self.prompt = prompt
        self._text = text
        self.accessibilityLabel = accessibilityLabel
        self.focusOnAppear = focusOnAppear
        self.focusRequest = focusRequest
        self.onEscape = onEscape
        self.onSubmit = onSubmit
    }

    var body: some View {
        NativeSearchField(
            prompt: prompt, text: $text, label: accessibilityLabel ?? prompt, focusOnAppear: focusOnAppear,
            focusRequest: focusRequest, onEscape: onEscape, onSubmit: onSubmit
        )
        .frame(maxWidth: .infinity)
    }
}

/// `SearchField`'s AppKit field.
private struct NativeSearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let label: String
    let focusOnAppear: Bool
    let focusRequest: Int
    let onEscape: (() -> Void)?
    let onSubmit: () -> Void

    @Environment(\.controlSize) private var controlSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FocusOnAppearSearchField {
        let field = FocusOnAppearSearchField()
        field.focusesOnAppear = focusOnAppear
        field.stringValue = text
        field.placeholderString = prompt
        field.setAccessibilityLabel(label)
        field.focusRingType = .default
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
        if field.placeholderString != prompt { field.placeholderString = prompt }
        if field.accessibilityLabel() != label { field.setAccessibilityLabel(label) }
        let size = Self.nativeSize(controlSize)
        if field.controlSize != size {
            field.controlSize = size
            field.font = .systemFont(ofSize: NSFont.systemFontSize(for: size))
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field else { return }
                field.window?.makeFirstResponder(field)
            }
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
        /// The last `focusRequest` acted on; the first one is the field's starting value, not a request.
        var focusRequest: Int

        init(_ parent: NativeSearchField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            update(field.stringValue)
        }

        /// The clear button and Esc empty the field through the action, not a text change.
        @objc func searched(_ sender: NSSearchField) { update(sender.stringValue) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)) where textView.string.isEmpty:
                // Esc with nothing typed: the screen's own way out, if it has one; otherwise the field's default.
                guard let onEscape = parent.onEscape else { return false }
                onEscape()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            default:
                return false
            }
        }

        private func update(_ value: String) {
            if parent.text != value { parent.text = value }
        }
    }
}

/// A search field that can become first responder once, when it first joins a window (`focusesOnAppear`).
final class FocusOnAppearSearchField: NSSearchField {
    var focusesOnAppear = false
    private var focusedOnce = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesOnAppear, !focusedOnce, let window else { return }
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
