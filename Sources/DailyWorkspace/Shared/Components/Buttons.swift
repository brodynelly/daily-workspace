import SwiftUI

/// The app's push buttons:
/// - `secondary` (the default): a raised fill inside a hairline control outline.
/// - `primary`: the same button in the indigo action color with contrasting ink. At most one per view.
/// - `danger`: the same button in the danger role, for destructive confirmations.
/// - `quiet`: borderless until hovered (inline and inspector actions), drawn by AppKit.
/// - `text`: a borderless button in the accent text colour (inline links such as "Open note"), drawn by AppKit.
/// Pressed, a push button takes its pressed state; disabled, it takes the disabled ground and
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        let pressed = configuration.isPressed && isEnabled
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        configuration.label
            .textRole(.label, lineBox: false)
            .lineLimit(1)
            .foregroundStyle(isEnabled ? ink : Theme.inkDisabled)
            .padding(.horizontal, PlaygroundPushButtonStyle.horizontalPadding(controlSize))
            .frame(minHeight: PlaygroundPushButtonStyle.height(controlSize))
            .background {
                ZStack {
                    shape.fill(backgroundFill)
                    if variant == .secondary {
                        shape.strokeBorder(isEnabled ? Theme.border : Theme.separator, lineWidth: Metrics.borderWidth)
                    } else if !isEnabled {
                        shape.strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth)
                    }
                }
                .shadow(
                    color: secondaryShadowColor(pressed: pressed),
                    radius: 2, y: 1)
            }
            .contentShape(shape)
            .opacity(pressed ? 0.88 : 1)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .onHover { hovered = $0 }
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: pressed)
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }

    private var backgroundFill: Color {
        guard isEnabled else { return Theme.surfaceDisabled }
        if variant == .secondary && hovered { return Theme.fill }
        return fill
    }

    private func secondaryShadowColor(pressed: Bool) -> Color {
        guard variant == .secondary, isEnabled, !pressed else { return .clear }
        return colorScheme == .dark ? Theme.scrim.opacity(0.22) : Theme.ink.opacity(0.06)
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
    /// The one primary action of a view.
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
