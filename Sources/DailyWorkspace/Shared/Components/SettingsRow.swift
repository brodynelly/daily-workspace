import SwiftUI

/// A titled setting, like a row of a macOS grouped form: the title (with an optional badge), a muted description
/// under it, and the control trailing. Rows are separated by hairlines; pass `divider: false` on the last one, and
/// on every row inside a native `Form` (the form draws its own separators). `stacked` puts the control under the
/// text. The title is not a heading.
struct SettingsRow<Badge: View, Control: View>: View {
    let title: String
    var description: String?
    var stacked = false
    var divider = true
    @ViewBuilder var badge: Badge
    @ViewBuilder var control: Control

    init(
        _ title: String, description: String? = nil, stacked: Bool = false, divider: Bool = true,
        @ViewBuilder badge: () -> Badge, @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.description = description
        self.stacked = stacked
        self.divider = divider
        self.badge = badge()
        self.control = control()
    }

    var body: some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.s4))
        layout {
            VStack(alignment: .leading, spacing: Space.sHalf) {
                HStack(spacing: Space.s2) {
                    Text(title).textRole(.body, lineBox: false).foregroundStyle(Theme.ink)
                    badge
                }
                if let description {
                    Text(description)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.s2) { control }.fixedSize()
        }
        .padding(.vertical, Space.s2Half)
        .overlay(alignment: .bottom) { if divider { Hairline() } }
        .accessibilityElement(children: .contain)
    }
}

extension SettingsRow where Badge == EmptyView {
    init(
        _ title: String, description: String? = nil, stacked: Bool = false, divider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.init(
            title, description: description, stacked: stacked, divider: divider, badge: { EmptyView() },
            control: control)
    }
}
