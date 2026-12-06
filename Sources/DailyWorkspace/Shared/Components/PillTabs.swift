import SwiftUI

/// Compact segmented tabs for a screen's own views (Projects' Board, Expertise, Prompts, Roots; Cards and Graph):
/// an Apps SDK UI recessed track (`Theme.segmentedTrack`) with an elevated sliding thumb (`Theme.segmentedThumb`).
/// Left and Right move between options while the row has focus; each option is a button with the selected trait.
struct PillTabs<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var help: (Value) -> String = { _ in "" }

    @FocusState private var focused: Bool
    @State private var hovered: Value?
    @Namespace private var thumbNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.sHalf) {
            ForEach(options, id: \.self) { option in
                pill(option)
            }
        }
        .padding(Space.sHalf)
        .background(Capsule(style: .continuous).fill(Theme.segmentedTrack))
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
        .animation(Motion.move(reduceMotion: reduceMotion), value: selection)
    }

    private func pill(_ option: Value) -> some View {
        let chosen = option == selection
        let isHovered = hovered == option
        return Button {
            selection = option
        } label: {
            Text(title(option))
                .textRole(.label, lineBox: false)
                .fontWeight(chosen ? .semibold : .medium)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(chosen || isHovered ? Theme.ink : Theme.inkMuted)
                .padding(.horizontal, Space.s3)
                .frame(minHeight: Metrics.controlMd - Space.s1)
                .background {
                    if chosen {
                        Capsule(style: .continuous)
                            .fill(Theme.segmentedThumb)
                            .elevation(.e100)
                            .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                    } else if isHovered {
                        Capsule(style: .continuous)
                            .fill(Theme.softFill)
                    }
                }
                .overlay {
                    if chosen && focused {
                        Capsule(style: .continuous)
                            .strokeBorder(Theme.focusRing, lineWidth: Metrics.markStroke)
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
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: isHovered)
        .help(help(option))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
