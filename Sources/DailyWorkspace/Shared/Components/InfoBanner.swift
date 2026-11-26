import SwiftUI

/// A one-line status message above a screen's content: an info mark and the text on the quiet fill, ruled off
/// from the content by a hairline, like the bars macOS apps show above a document.
struct InfoBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(Theme.inkBody)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textRole(.bodySmall, lineBox: false)
        .padding(.horizontal, Space.s3)
        .padding(.vertical, Space.s2)
        .background(Theme.fill)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}
