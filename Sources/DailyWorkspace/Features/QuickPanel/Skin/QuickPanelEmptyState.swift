import SwiftUI

/// Shared empty-state hierarchy; callers own route wording and any keyboard-accessible actions.
struct QuickPanelEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .panelIcon(.hero)
                .foregroundStyle(PascalInk.tertiary)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .panelText(.title)
                .foregroundStyle(PascalInk.title)
            if !message.isEmpty {
                Text(message)
                    .panelText(.subtitle)
                    .foregroundStyle(PascalInk.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .frame(maxWidth: 360)
        .padding(PascalMetrics.edgeInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}
