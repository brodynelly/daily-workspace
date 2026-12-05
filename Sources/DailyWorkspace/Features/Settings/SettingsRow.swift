import SwiftUI

/// One row of a native settings `Form` for the AI sections: the title with its explanation as the label's second
/// text, and the control trailing (or under the label when `stacked`). The form draws its own separators, so
/// `divider` is kept only for older call sites and has no effect.
struct SettingsRow<Control: View>: View {
    let title: String
    var description: String?
    var stacked = false
    @ViewBuilder var control: Control

    init(
        _ title: String, description: String? = nil, stacked: Bool = false, divider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.description = description
        self.stacked = stacked
        self.control = control()
    }

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: Space.s2) {
                label
                control
            }
            .accessibilityElement(children: .contain)
        } else {
            LabeledContent {
                HStack(spacing: Space.s2) { control }.fixedSize()
            } label: {
                label
            }
        }
    }

    @ViewBuilder private var label: some View {
        Text(title)
        if let description {
            Text(description).settingsSubtitle()
        }
    }
}
