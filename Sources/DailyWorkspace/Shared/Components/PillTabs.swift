import SwiftUI

/// Compact tabs for a screen's own views (Projects' Board, Expertise, Prompts, Roots; Cards and Graph). Left and Right
/// move between them while the row has focus; each pill is a button with the selected trait.
struct PillTabs<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var help: (Value) -> String = { _ in "" }

    @FocusState private var focused: Bool
    @State private var hovered: Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.s1Half) {
            ForEach(options, id: \.self) { option in
                pill(option)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            guard let index = options.firstIndex(of: selection) else { return }
            switch direction {
            case .left where index > 0: selection = options[index - 1]
            case .right where index < options.count - 1: selection = options[index + 1]
            default: break
            }
        }
    }

    private func pill(_ option: Value) -> some View {
        let chosen = option == selection
        let isHovered = hovered == option
        return Button {
            selection = option
        } label: {
            Text(title(option))
                .textRole(chosen ? .label : .body, lineBox: false)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(chosen ? Theme.inkOnHighlight : (isHovered ? Theme.ink : Theme.inkBody))
                .padding(.horizontal, Space.s3)
                .frame(minHeight: Metrics.controlMd)
                .background {
                    Capsule(style: .continuous)
                        .fill(chosen ? Theme.highlight : (isHovered ? Theme.fillStrong : Theme.fill))
                }
                .overlay {
                    if chosen && focused {
                        Capsule(style: .continuous)
                            .strokeBorder(Theme.focusRing, lineWidth: Metrics.borderWidth)
                            .padding(-Space.sHalf)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hovered = option
            } else if hovered == option {
                hovered = nil
            }
        }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: chosen)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: isHovered)
        .help(help(option))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
