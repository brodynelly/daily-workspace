import SwiftUI

/// The app's push buttons:
/// - `secondary` (the default): a Playground push button, the raised fill inside a 2 pt control outline on a
///   2 pt hard shadow.
/// - `primary`: the same button in the yellow highlight with ink on it. At most one per view: yellow means you act.
/// - `danger`: the same button in the danger role, for destructive confirmations.
/// - `quiet`: borderless until hovered (inline and inspector actions), drawn by AppKit.
/// - `text`: a borderless button in the accent text colour (inline links such as "Open note"), drawn by AppKit.
/// Pressed, a push button drops onto its shadow; disabled, it loses the shadow and takes the disabled ground and
/// ink, never opacity. The size comes from the environment like any native control: write `.controlSize(.small)`
/// on the button or on a whole row, form or panel. `.workspace(_, size:)` fixes one button's size instead
/// (`small`, `medium` = regular, `large`), overriding the environment.
/// Toolbar items take no style at all: the window toolbar draws them.
struct WorkspaceButtonStyle: PrimitiveButtonStyle {
    enum Variant: Sendable { case secondary, primary, quiet, danger, text }
    enum Size: Sendable { case small, medium, large }

    var variant: Variant = .secondary
    /// A fixed size, or nil to take the environment's control size.
    var size: Size?

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if let controlSize {
            styled(Button(configuration)).controlSize(controlSize)
        } else {
            styled(Button(configuration))
        }
    }

    @ViewBuilder private func styled(_ button: Button<Configuration.Label>) -> some View {
        switch variant {
        case .secondary, .primary, .danger: button.buttonStyle(PlaygroundPushButtonStyle(variant: variant))
        case .quiet: button.buttonStyle(.borderless)
        case .text: button.buttonStyle(.borderless).foregroundStyle(Theme.accentText)
        }
    }

    private var controlSize: ControlSize? {
        switch size {
        case nil: return nil
        case .small: return .small
        case .medium: return .regular
        case .large: return .large
        }
    }
}

/// The Playground push button behind `secondary`, `primary` and `danger`.
struct PlaygroundPushButtonStyle: ButtonStyle {
    let variant: WorkspaceButtonStyle.Variant

    func makeBody(configuration: Configuration) -> some View {
        PlaygroundPushButton(configuration: configuration, variant: variant)
    }

    /// The button's height for a control size: 22, 28 or 32 pt.
    static func height(_ controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini, .small: return Metrics.controlSm
        case .large, .extraLarge: return Metrics.controlLg
        default: return Metrics.controlMd
        }
    }

    /// The label's inset from the button's sides for a control size.
    static func horizontalPadding(_ controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini, .small: return Space.s2
        case .large, .extraLarge: return Space.s4
        default: return Space.s3
        }
    }

    /// The fill and the ink on it, as tokens (for contrast checks).
    static func tokens(_ variant: WorkspaceButtonStyle.Variant) -> (fill: ColorToken, ink: ColorToken) {
        switch variant {
        case .primary: return (.highlight, .inkOnHighlight)
        case .danger: return (.danger, .inkOnDanger)
        default: return (.surfaceRaised, .ink)
        }
    }
}

private struct PlaygroundPushButton: View {
    let configuration: ButtonStyleConfiguration
    let variant: WorkspaceButtonStyle.Variant

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed && isEnabled
        let drop = pressed ? Metrics.shadowOffsetSmall : 0
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        configuration.label
            .textRole(.label, lineBox: false)
            .lineLimit(1)
            .foregroundStyle(isEnabled ? ink : Theme.inkDisabled)
            .padding(.horizontal, PlaygroundPushButtonStyle.horizontalPadding(controlSize))
            .frame(minHeight: PlaygroundPushButtonStyle.height(controlSize))
            .background {
                ZStack {
                    if isEnabled && !pressed {
                        shape.fill(Theme.edge).offset(x: Metrics.shadowOffsetSmall, y: Metrics.shadowOffsetSmall)
                    }
                    shape.fill(isEnabled ? fill : Theme.surfaceDisabled)
                    shape.strokeBorder(isEnabled ? Theme.controlEdge : Theme.border, lineWidth: Metrics.edgeWidth)
                }
            }
            .contentShape(shape)
            .offset(x: drop, y: drop)
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: pressed)
    }

    private var fill: Color {
        switch variant {
        case .primary: return Theme.highlight
        case .danger: return Theme.danger
        default: return Theme.surfaceRaised
        }
    }

    private var ink: Color {
        switch variant {
        case .primary: return Theme.inkOnHighlight
        case .danger: return Theme.inkOnDanger
        default: return Theme.ink
        }
    }
}

extension PrimitiveButtonStyle where Self == WorkspaceButtonStyle {
    /// The default button: a Playground push button.
    static var secondary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .secondary) }
    /// The one primary action of a view: the yellow highlight.
    static var primary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .primary) }
    /// Borderless.
    static var quiet: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .quiet) }
    /// A destructive action.
    static var danger: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .danger) }
    /// An accent link.
    static var text: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .text) }

    /// One button at a fixed size, whatever the environment's control size.
    static func workspace(_ variant: WorkspaceButtonStyle.Variant, size: WorkspaceButtonStyle.Size) -> Self {
        WorkspaceButtonStyle(variant: variant, size: size)
    }
}

/// A small set of mutually exclusive choices: the native segmented control. Not an accent: choosing a mode
/// is not a call to action. In a narrow window's toolbar More menu it becomes the menu's checkable items.
struct SegmentedControl<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    @Environment(\.inToolbarOverflow) private var inToolbarOverflow

    init(_ label: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
        self.label = label
        self._selection = selection
        self.options = options
    }

    var body: some View {
        if inToolbarOverflow {
            picker.pickerStyle(.inline)
        } else {
            picker
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(label)
        }
    }

    private var picker: some View {
        Picker(label, selection: $selection) {
            ForEach(options.indices, id: \.self) { index in
                Text(options[index].title).tag(options[index].value)
            }
        }
    }
}
