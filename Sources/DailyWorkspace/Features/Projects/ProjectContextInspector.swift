import DailyCore
import SwiftUI

/// Projects › Notes & context, in the window inspector: the selected Luuna project's vault hub when an association
/// links one (its goal, where you left off, decisions, repositories and facts, with Open in Notes and Unlink), or
/// a picker to link a project note from 01-projects; then the project's runtime facts. Linking and unlinking change
/// only the app's associations.json; nothing is sent to Luuna and no note is written.
struct ProjectContextInspector: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var vaultSession: VaultSession
    @State private var picked: String?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                Text("Notes & context")
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let detail = projects.detail {
                    hubActions(detail)
                    ProjectDetailCard()
                } else if projects.selectedLuuna != nil {
                    link
                } else {
                    Text("Choose a project to see its notes and context.")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                if let message { ReasonNote(message, tone: .danger) }
                if let binding = projects.selectedLuuna {
                    LuunaProjectFacts(binding: binding)
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.surface)
    }

    private func hubActions(_ detail: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(verbatim: detail.hub.title)
                .textRole(.bodyStrong, lineBox: false)
                .foregroundStyle(Theme.ink)
                .help(detail.hub.path)
                .accessibilityValue(Text(verbatim: detail.hub.path))
            HStack(spacing: Space.s2) {
                Button("Open in Notes") { model.openNote(detail.hub.path) }
                    .buttonStyle(.workspace(.secondary, size: .small))
                    .help("Open \(detail.hub.path) in Notes")
                if projects.selectedLuuna != nil, detail.association?.luuna != nil {
                    Button("Unlink") { message = projects.unbindLuuna() }
                        .buttonStyle(.workspace(.text, size: .small))
                        .disabled(!projects.canEditAssociations)
                        .help("Remove the link from associations.json. Nothing changes in the note or in Luuna.")
                }
            }
        }
    }

    @ViewBuilder private var link: some View {
        let hubs = projects.hubs?.value ?? []
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("No project note is linked")
                .textRole(.label, lineBox: false)
                .foregroundStyle(Theme.ink)
            if vaultSession.vault == nil {
                Text("Choose a vault to link one of its project notes.")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                Button(AppCommand.chooseVault.title) { model.chooseVault() }
                    .buttonStyle(.workspace(.secondary, size: .small))
            } else if let observation = projects.hubs, hubs.isEmpty {
                ObservedSourceLine(status: ProjectList.status(of: observation))
            } else {
                Text(
                    "Link a note from 01-projects to keep its goal, decisions and where you left off beside this project."
                )
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                Picker("Project note", selection: $picked) {
                    Text("Choose a project note").tag(String?.none)
                    ForEach(hubs) { hub in
                        Text(verbatim: hub.title).tag(Optional(hub.path))
                    }
                }
                .labelsHidden()
                Button("Link") {
                    guard let picked else { return }
                    message = projects.linkHub(path: picked)
                }
                .buttonStyle(.workspace(.primary, size: .small))
                .disabled(picked == nil || !projects.canEditAssociations)
                .help("Only the app's associations.json changes.")
            }
        }
    }
}
