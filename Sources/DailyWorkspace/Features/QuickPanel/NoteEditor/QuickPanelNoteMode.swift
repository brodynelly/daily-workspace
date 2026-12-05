import SwiftUI

/// How the note popup dresses each kind of note, so a fleeting thought, today's note, a vault note and a Luuna
/// ticket each look like what they are: a coloured badge with the kind's symbol and name over the title, a soft wash
/// of the same colour behind the header, and a hint in the footer until the note changes.
struct QuickPanelNoteMode: Equatable {
    let label: String
    let symbol: String
    let tint: Color
    let hint: String

    init(_ kind: QuickPanelNoteDocument.Kind) {
        switch kind {
        case .fleetingNote:
            self.init(label: "Fleeting note", symbol: "sparkles", tint: PascalInk.gold, hint: "Jot it down · ⌘S saves")
        case .dailyNote:
            self.init(
                label: "Today's note", symbol: "sun.max.fill", tint: PascalInk.cyan, hint: "⌘S saves today's note")
        case .note:
            self.init(label: "Note", symbol: "doc.text.fill", tint: Self.violet, hint: "⌘S saves to the vault")
        case .ticket:
            self.init(
                label: "Luuna ticket", symbol: "ticket.fill", tint: PascalInk.coral, hint: "⌘S updates the ticket")
        }
    }

    private init(label: String, symbol: String, tint: Color, hint: String) {
        self.label = label
        self.symbol = symbol
        self.tint = tint
        self.hint = hint
    }

    private static let violet = Color(.sRGB, red: 178 / 255, green: 150 / 255, blue: 255 / 255, opacity: 1)
}

/// The kind's badge: its symbol and name in its colour on a soft capsule of the same colour.
struct QuickPanelNoteModeBadge: View {
    let mode: QuickPanelNoteMode

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: mode.symbol)
                .font(.system(size: 9, weight: .bold))
                .accessibilityHidden(true)
            Text(mode.label)
                .panelText(.caption, weight: .semibold)
        }
        .foregroundStyle(mode.tint)
        .padding(.horizontal, 8)
        .frame(height: PascalMetrics.tagHeight)
        .background(Capsule().fill(mode.tint.opacity(0.16)))
        .overlay(Capsule().strokeBorder(mode.tint.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(mode.label)
    }
}
