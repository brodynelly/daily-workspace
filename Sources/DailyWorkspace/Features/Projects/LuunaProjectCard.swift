import DailyCore
import SwiftUI

/// A project in the list, with a clean neutral surface and hover/selected states.
struct LuunaProjectCard: View {
    let record: LuunaProjectRecord
    let secondLine: String?
    let selected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: Space.s2) {
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    Text(verbatim: record.name)
                        .textRole(.bodyStrong, lineBox: false)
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
                    .foregroundStyle(selected ? Theme.ink : (hovered ? Theme.inkBody : Theme.inkMuted))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.s3)
            .padding(.vertical, Space.s2Half)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(backgroundFill, edge: selected ? Theme.edge : nil, radius: Radius.md)
            .shadow(
                color: selected && colorScheme == .light ? Color.black.opacity(0.06) : .clear,
                radius: Elevation.e100.radius(), x: 0, y: Elevation.e100.yOffset()
            )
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

    private var backgroundFill: Color {
        if selected { return Theme.sidebarSelected }
        return hovered ? Theme.softFill : .clear
    }
}
