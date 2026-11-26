import SwiftUI

/// The one place that explains a missing or unusable vault and offers Choose Vault… (`AppCommand.chooseVault`).
/// - `inline`: the vault state's mark and the reason, then the button, inside a section.
/// - `fullScreen`: the compact `EmptyState` where the screen's content would start (top-aligned, never a box
///   floating mid-page), with Choose Vault… as the view's one primary action.
struct VaultStatusView: View {
    enum Style { case inline, fullScreen }

    @EnvironmentObject private var model: AppModel
    let state: VaultSession.State
    var style: Style = .fullScreen

    var body: some View {
        switch style {
        case .inline:
            VStack(alignment: .leading, spacing: Space.s2) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                    ToneMark(tone: tone)
                    Text(copy.description)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                chooseButton.buttonStyle(.secondary)
            }
            .accessibilityElement(children: .contain)
        case .fullScreen:
            EmptyState(copy.title, description: copy.description, systemImage: copy.symbol, tone: tone) {
                chooseButton.buttonStyle(.primary)
            }
        }
    }

    /// The vault state's tone; a connected vault shown here (the copy then reads "No vault selected") is neutral,
    /// never green.
    private var tone: Tone {
        if case .available = state { return .neutral }
        return state.statusTone
    }

    private var chooseButton: some View {
        Button(AppCommand.chooseVault.title) { model.chooseVault() }
            .help("Choose the folder of your Obsidian vault")
    }

    private struct Copy {
        let title: String
        let symbol: String
        let description: String
    }

    private var copy: Copy {
        switch state {
        case .notConfigured, .available:
            return Copy(
                title: "No vault selected", symbol: "folder.badge.questionmark",
                description: "Choose the folder of your Obsidian vault. Notes stay plain Markdown files there.")
        case .needsReauthorization:
            return Copy(
                title: "Vault access needed", symbol: "lock",
                description:
                    "macOS no longer lets the app open the vault. Choose the folder again to restore access.")
        case .unavailable(let why):
            return Copy(title: "Vault unavailable", symbol: "exclamationmark.triangle", description: why)
        }
    }
}
