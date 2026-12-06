import DailyCore
import SwiftUI

/// A project in the list, with a stable colour marker and a clear selected state.
struct LuunaProjectCard: View {
    let record: LuunaProjectRecord
    let secondLine: String?
    let selected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Space.s2) {
                RoundedRectangle(cornerRadius: Radius.sm)
                    .fill(Wash.stable(for: record.id).color)
                    .frame(width: 4)
                    .accessibilityHidden(true)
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
                Image(systemName: "chevron.right")
                    .iconRole(.inline)
                    .foregroundStyle(selected ? Theme.accentText : Theme.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(selected ? Theme.surfaceMuted : Theme.surfaceRaised, edge: selected ? Theme.accent : Theme.edge)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: selected)
        .help(record.id)
        .accessibilityLabel(Text(verbatim: record.name))
        .accessibilityValue(Text(verbatim: record.id))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
