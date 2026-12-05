import SwiftUI

/// Playroom tabs: a row of outlined pills, the chosen one filled cobalt with white text and lifted on a small hard
/// shadow. For a screen's own views (Projects' Board, Expertise, Prompts, Roots; Cards and Graph). Left and Right
/// move between them while the row has focus; each pill is a button with the selected trait.
struct PillTabs<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var help: (Value) -> String = { _ in "" }

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.s2) {
            ForEach(options, id: \.self) { option in
                pill(option)
            }
        }
        .padding(.trailing, Metrics.shadowOffsetSmall)
        .padding(.bottom, Metrics.shadowOffsetSmall)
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
        return Button {
            selection = option
        } label: {
            Text(title(option))
                .textRole(.label, lineBox: false)
                .foregroundStyle(chosen ? Theme.inkOnAccent : Theme.ink)
                .padding(.horizontal, Space.s3)
                .frame(minHeight: Metrics.controlMd)
                .background {
                    ZStack {
                        if chosen {
                            Capsule(style: .continuous).fill(Theme.edge)
                                .offset(x: Metrics.shadowOffsetSmall, y: Metrics.shadowOffsetSmall)
                        }
                        Capsule(style: .continuous).fill(chosen ? Wash.cobalt : Theme.surfaceRaised)
                        Capsule(style: .continuous)
                            .strokeBorder(
                                chosen && focused ? Theme.focusRing : Theme.edge, lineWidth: Metrics.edgeWidth)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help(option))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
