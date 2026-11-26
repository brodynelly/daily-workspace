import SwiftUI

/// A form field: the label (label role) above the control, an optional muted hint under it. The label is the
/// control's accessible name.
struct LabeledField<Content: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder var content: Content

    init(_ label: String, hint: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.hint = hint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label)
                .textRole(.label, lineBox: false)
                .foregroundStyle(Theme.ink)
                .accessibilityHidden(true)
            content.accessibilityLabel(label)
            if let hint {
                Text(hint)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A text field in the native macOS bezel (`.roundedBorder`): the system focus ring, disabled look, Increase
/// Contrast and control size, with body text (or the mono role for paths, URLs and ids). `focused` is kept for
/// existing call sites; the system draws focus itself.
struct FieldChrome: ViewModifier {
    var focused: Bool
    var monospaced = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.roundedBorder)
            .font(monospaced ? TextRole.mono.font : TextRole.body.font)
    }
}

extension View {
    /// Draws the native text field bezel around a text field; `focused` is accepted for existing call sites.
    func fieldChrome(focused: Bool, monospaced: Bool = false) -> some View {
        modifier(FieldChrome(focused: focused, monospaced: monospaced))
    }
}

/// The end of a form: a muted hint on the left and the actions on the right, the primary last. The actions keep
/// the right edge even when the hint wraps.
struct FormFooter<Actions: View>: View {
    var hint: String?
    @ViewBuilder var actions: Actions

    init(hint: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.hint = hint
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.s4) {
            Text(hint ?? "")
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(hint == nil)
            HStack(spacing: Space.s2) { actions }.fixedSize()
        }
    }
}
