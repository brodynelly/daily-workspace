import SwiftUI

/// An icon-only button for rows and toolbars: transparent at rest, soft ghost pill (`Theme.softFill`) on hover.
/// `label` is both the tooltip and the accessible name, so an icon never stands alone.
struct RowIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .iconRole(.control)
                .foregroundStyle(isEnabled ? (hovered ? Theme.ink : Theme.inkBody) : Theme.inkDisabled)
                .frame(width: Metrics.controlSm, height: Metrics.controlSm)
                .background(Capsule(style: .continuous).fill(hovered && isEnabled ? Theme.softFill : .clear))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}
