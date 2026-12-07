import SwiftUI

/// Display-only search text; the owning page retains keyboard handling and its accessible label.
struct QuickPanelSearchLine: View {
    let query: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 1) {
            if query.isEmpty { caret }
            Text(query.isEmpty ? placeholder : query)
                .panelText(.body)
                .foregroundStyle(query.isEmpty ? PascalInk.tertiary : PascalInk.primary)
                .lineLimit(1)
            if !query.isEmpty { caret }
        }
    }

    private var caret: some View {
        Rectangle()
            .fill(PascalInk.primary)
            .frame(width: 1.5, height: PanelText.body.size + 2)
            .accessibilityHidden(true)
    }
}
