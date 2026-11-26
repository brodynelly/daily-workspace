import SwiftUI

/// The app's push buttons, drawn by AppKit so they match every other Mac app (size, focus ring, glass,
/// Increase Contrast, the disabled look):
/// - `secondary` (the default): a bordered push button.
/// - `primary`: the bordered prominent button in the accent. At most one per view: the accent means you act.
/// - `quiet`: borderless until hovered (inline and inspector actions).
/// - `danger`: a prominent button in the danger role, for destructive confirmations.
/// - `text`: a borderless button in the accent text colour (inline links such as "Open note").
/// Sizes map to the native control sizes: `small`, `medium` (regular) and `large`.
/// Toolbar items take no style at all: the window toolbar draws them.
struct WorkspaceButtonStyle: PrimitiveButtonStyle {
    enum Variant: Sendable { case secondary, primary, quiet, danger, text }
    enum Size: Sendable { case small, medium, large }

    var variant: Variant = .secondary
    var size: Size = .medium

    func makeBody(configuration: Configuration) -> some View {
        styled(Button(configuration)).controlSize(controlSize)
    }

    @ViewBuilder private func styled(_ button: Button<Configuration.Label>) -> some View {
        switch variant {
        case .secondary: button.buttonStyle(.bordered)
        case .primary: button.buttonStyle(.borderedProminent).tint(Theme.accent)
        case .quiet: button.buttonStyle(.borderless)
        case .danger: button.buttonStyle(.borderedProminent).tint(Theme.danger)
        case .text: button.buttonStyle(.borderless).foregroundStyle(Theme.accentText)
        }
    }

    private var controlSize: ControlSize {
        switch size {
        case .small: return .small
        case .medium: return .regular
        case .large: return .large
        }
    }
}

extension PrimitiveButtonStyle where Self == WorkspaceButtonStyle {
    /// The default button: a native bordered push button.
    static var secondary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .secondary) }
    /// The one primary action of a view: the accent, prominent.
    static var primary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .primary) }
    /// Borderless.
    static var quiet: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .quiet) }
    /// A destructive action.
    static var danger: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .danger) }
    /// An accent link.
    static var text: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .text) }

    static func workspace(_ variant: WorkspaceButtonStyle.Variant, size: WorkspaceButtonStyle.Size) -> Self {
        WorkspaceButtonStyle(variant: variant, size: size)
    }
}

/// A small set of mutually exclusive choices: the native segmented control. Not an accent: choosing a mode
/// is not a call to action.
struct SegmentedControl<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    init(_ label: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
        self.label = label
        self._selection = selection
        self.options = options
    }

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options.indices, id: \.self) { index in
                Text(options[index].title).tag(options[index].value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(label)
    }
}
