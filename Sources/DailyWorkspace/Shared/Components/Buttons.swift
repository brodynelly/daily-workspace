import SwiftUI

/// The app's push buttons (Apps SDK UI pill language):
/// - `secondary` (the default): an outline pill (`Theme.surfaceRaised` + `Theme.border` hairline, `Theme.softFill` on hover).
/// - `soft`: ChatGPT's signature borderless soft secondary pill (`Theme.softFill` -> `softFillHover` -> `softFillActive`).
/// - `primary`: solid monochrome CTA (`Theme.highlight` / `Theme.inkOnHighlight`). At most one per view.
/// - `danger`: solid destructive pill (`Theme.danger` / `Theme.inkOnDanger`).
/// - `quiet`: ghost pill — transparent at rest, `Theme.softFill` on hover, `Theme.softFillHover` on press.
/// - `text`: borderless inline link in `Theme.accentText` with underline on hover.
/// Pressed, push buttons shift color and scale to 0.98 (instant under Reduce Motion); disabled uses the disabled
/// ground and ink, never opacity. The size comes from the environment like any native control: write
/// `.controlSize(.small)` on the button or on a whole row, form or panel. `.workspace(_, size:)` fixes one button's
/// size instead (`small`, `medium` = regular, `large`), overriding the environment.
/// Toolbar items take no style at all: the window toolbar draws them.
struct WorkspaceButtonStyle: PrimitiveButtonStyle {
    enum Variant: Sendable { case secondary, soft, primary, quiet, danger, text }
    enum Size: Sendable { case small, medium, large }

    var variant: Variant = .secondary
    /// A fixed size, or nil to take the environment's control size.
    var size: Size?
    /// Pill (`Capsule`) by default; pass `false` for rounded `Radius.md` corners.
    var pill = true

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if let controlSize {
            styled(Button(configuration)).controlSize(controlSize)
        } else {
            styled(Button(configuration))
        }
    }

    @ViewBuilder private func styled(_ button: Button<Configuration.Label>) -> some View {
        switch variant {
        case .secondary, .soft, .primary, .danger, .quiet:
            button.buttonStyle(PlaygroundPushButtonStyle(variant: variant, pill: pill))
        case .text:
            button.buttonStyle(TextLinkButtonStyle())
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

/// The push button behind `secondary`, `soft`, `primary`, `danger` and `quiet`.
struct PlaygroundPushButtonStyle: ButtonStyle {
    let variant: WorkspaceButtonStyle.Variant
    var pill = true

    func makeBody(configuration: Configuration) -> some View {
        PlaygroundPushButton(configuration: configuration, variant: variant, pill: pill)
    }

    /// The button's height for a control size: 22, 28 or 32 pt.
    static func height(_ controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini, .small: return Metrics.controlSm
        case .large, .extraLarge: return Metrics.controlLg
        default: return Metrics.controlMd
        }
    }

    /// The label's horizontal inset for a control size (pill-scaled gutters).
    static func horizontalPadding(_ controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini, .small: return Space.s2Half
        case .large, .extraLarge: return Space.s4
        default: return Space.s3 + Space.sHalf
        }
    }

    /// The fill and the ink on it, as opaque tokens (for WCAG contrast checks).
    static func tokens(_ variant: WorkspaceButtonStyle.Variant) -> (fill: ColorToken, ink: ColorToken) {
        switch variant {
        case .primary: return (.highlight, .inkOnHighlight)
        case .danger: return (.danger, .inkOnDanger)
        case .soft: return (.fill, .ink)
        default: return (.surfaceRaised, .ink)
        }
    }
}

private struct PlaygroundPushButton: View {
    let configuration: ButtonStyleConfiguration
    let variant: WorkspaceButtonStyle.Variant
    let pill: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let pressed = configuration.isPressed && isEnabled
        let shape = ButtonChromeShape(pill: pill)
        labelView
            .lineLimit(1)
            .foregroundStyle(isEnabled ? foregroundColor : Theme.inkDisabled)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: PlaygroundPushButtonStyle.height(controlSize))
            .background {
                ZStack {
                    shape.fill(backgroundFill(pressed: pressed))
                    if variant == .secondary {
                        shape.strokeBorder(
                            isEnabled ? Theme.border : Theme.separator, lineWidth: Metrics.borderWidth)
                    } else if !isEnabled && variant != .quiet {
                        shape.strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth)
                    }
                }
            }
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .onHover { hovered = $0 }
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: pressed)
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }

    @ViewBuilder private var labelView: some View {
        if controlSize == .mini || controlSize == .small {
            configuration.label
                .textRole(.bodySmall, lineBox: false)
                .fontWeight(.medium)
        } else {
            configuration.label
                .textRole(.label, lineBox: false)
        }
    }

    private var horizontalPadding: CGFloat {
        if variant == .quiet {
            switch controlSize {
            case .mini, .small: return Space.s2
            case .large, .extraLarge: return Space.s3
            default: return Space.s2Half
            }
        }
        return PlaygroundPushButtonStyle.horizontalPadding(controlSize)
    }

    private func backgroundFill(pressed: Bool) -> Color {
        guard isEnabled else { return variant == .quiet ? .clear : Theme.surfaceDisabled }
        switch variant {
        case .primary: return stateColor(Theme.highlight, Theme.highlightHover, Theme.highlightActive, pressed: pressed)
        case .soft: return stateColor(Theme.softFill, Theme.softFillHover, Theme.softFillActive, pressed: pressed)
        case .secondary: return stateColor(Theme.surfaceRaised, Theme.softFill, Theme.softFillHover, pressed: pressed)
        case .danger: return Theme.danger
        case .quiet: return stateColor(.clear, Theme.softFill, Theme.softFillHover, pressed: pressed)
        case .text: return .clear
        }
    }

    private func stateColor(_ rest: Color, _ hover: Color, _ active: Color, pressed: Bool) -> Color {
        pressed ? active : (hovered ? hover : rest)
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary: return Theme.inkOnHighlight
        case .danger: return Theme.inkOnDanger
        case .quiet: return hovered ? Theme.ink : Theme.inkBody
        default: return Theme.ink
        }
    }
}

private struct ButtonChromeShape: InsettableShape {
    let pill: Bool
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        if pill {
            return Capsule(style: .continuous).path(in: insetRect)
        }
        return RoundedRectangle(cornerRadius: max(0, Radius.md - insetAmount), style: .continuous).path(in: insetRect)
    }

    func inset(by amount: CGFloat) -> ButtonChromeShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

private struct TextLinkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .underline(hovered && isEnabled)
            .foregroundStyle(isEnabled ? Theme.accentText : Theme.inkDisabled)
            .opacity(configuration.isPressed && isEnabled ? 0.75 : 1)
            .onHover { hovered = $0 }
    }
}

extension PrimitiveButtonStyle where Self == WorkspaceButtonStyle {
    /// The default outline pill button.
    static var secondary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .secondary) }
    /// A borderless soft secondary pill button.
    static var soft: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .soft) }
    /// The one primary action of a view.
    static var primary: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .primary) }
    /// A ghost pill button: transparent at rest, soft fill on hover.
    static var quiet: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .quiet) }
    /// A destructive action.
    static var danger: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .danger) }
    /// An accent link with underline on hover.
    static var text: WorkspaceButtonStyle { WorkspaceButtonStyle(variant: .text) }

    /// One button at a fixed size, whatever the environment's control size.
    static func workspace(
        _ variant: WorkspaceButtonStyle.Variant, size: WorkspaceButtonStyle.Size, pill: Bool = true
    ) -> Self {
        WorkspaceButtonStyle(variant: variant, size: size, pill: pill)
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
