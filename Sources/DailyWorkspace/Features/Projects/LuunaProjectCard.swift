import DailyCore
import SwiftUI

/// One project in the Projects list: a Playroom card on the project's own wash (`Wash.stable(for:)`, the colour it
/// has everywhere), its name in the display face and the id or linked note under it. The selected project is
/// lifted on a deeper shadow with the accent outline and the selected trait.
struct LuunaProjectCard: View {
    let record: LuunaProjectRecord
    let secondLine: String?
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Space.s2) {
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    Text(verbatim: record.name)
                        .textRole(.sectionTitle, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let secondLine {
                        Text(verbatim: secondLine)
                            .textRole(.monoCaption, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Space.s1)
                Image(systemName: selected ? "arrow.right.circle.fill" : "arrow.up.right")
                    .iconRole(.inline)
                    .foregroundStyle(selected ? Theme.ink : Theme.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                PlaygroundCardShape(
                    radius: Radius.md, fill: Wash.stable(for: record.id).color,
                    edge: selected ? Theme.accent : Theme.edge,
                    shadow: selected || hovered ? Metrics.shadowOffset : Metrics.shadowOffsetSmall)
            }
            .offset(x: selected ? -1 : 0, y: selected ? -1 : 0)
            .padding(.trailing, Metrics.shadowOffset)
            .padding(.bottom, Metrics.shadowOffset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: selected)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help(record.id)
        .accessibilityLabel(Text(verbatim: record.name))
        .accessibilityValue(Text(verbatim: record.id))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
