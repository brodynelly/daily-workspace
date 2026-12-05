import DailyCore
import SwiftUI

/// The selected project's Luuna binding, read-only. With a binding it shows the connection, the bound project's
/// identity and facts, and its component status, each with when it was last observed; values kept from an earlier
/// read are marked stale. Its board and tickets follow (`LuunaProjectWork`). Without a binding it offers to link
/// a Luuna project. Linking and unlinking change only the app's `associations.json`; nothing is ever sent to
/// Luuna but its read-only reads.
struct LuunaProjectPanel: View {
    let association: ProjectAssociation?

    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var projects: ProjectsStore
    @State private var projectID = ""
    @State private var picked: String?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s5) {
            Panel("Luuna", variant: .subpanel) {
                if association?.luuna != nil {
                    Button("Unlink") { message = projects.unbindLuuna() }
                        .buttonStyle(.workspace(.secondary, size: .small))
                        .disabled(!projects.canEditAssociations)
                        .help("Remove the link from associations.json. Nothing changes in Luuna.")
                }
            } content: {
                ObservedSourceLine(status: LuunaStatusWords.connection(luuna))
                if let binding = association?.luuna {
                    bound(binding)
                } else {
                    link
                }
                if let message { ReasonNote(message, tone: .danger) }
            }
            if let binding = association?.luuna {
                LuunaProjectWork(binding: binding)
            }
        }
    }

    // MARK: Bound

    @ViewBuilder private func bound(_ binding: LuunaProjectBinding) -> some View {
        let view = luuna.project.value
        VStack(alignment: .leading, spacing: Space.s2Half) {
            ProjectFact("Runtime") { mono(binding.origin.description) }
            ProjectFact("Project ID") { mono(binding.projectID) }
            if let record = view?.project {
                ProjectFact("Name") { Text(verbatim: record.name) }
                if let revision = record.revision { ProjectFact("Revision") { Text(verbatim: "\(revision)") } }
                if let hash = record.manifestHash { ProjectFact("Manifest hash") { mono(hash) } }
                if let updated = record.updatedAt { ProjectFact("Updated") { LuunaTimeText(raw: updated) } }
            }
            ForEach(Array((view?.repositories ?? []).enumerated()), id: \.offset) { _, repository in
                ProjectFact("Repository") {
                    VStack(alignment: .leading, spacing: Space.sHalf) {
                        mono(repository.repositoryID)
                        if let path = repository.localPath {
                            PathText(path: path, url: URL(fileURLWithPath: path), name: "checkout")
                        }
                    }
                }
            }
        }
        LuunaObservedNote(name: "Project", observation: luuna.project, origin: luuna.origin)
        components
    }

    private func mono(_ value: String) -> some View {
        Text(verbatim: value).font(TextRole.mono.font).textSelection(.enabled)
    }

    @ViewBuilder private var components: some View {
        if let status = luuna.components.value {
            VStack(alignment: .leading, spacing: Space.s2) {
                ProjectFact("Components") {
                    VStack(alignment: .leading, spacing: Space.s1) {
                        Text(status.enabled ? "Enabled" : "Not enabled")
                        if let reason = status.reason {
                            Text(verbatim: reason)
                                .textRole(.bodySmall, lineBox: false)
                                .foregroundStyle(Theme.inkBody)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                ForEach(Array((status.adapters ?? []).enumerated()), id: \.offset) { _, adapter in
                    ProjectFact(adapter.name.rawValue) {
                        HStack(spacing: Space.s2) {
                            if let state = adapter.status {
                                StatusBadge(state.rawValue, tone: LuunaStatusWords.tone(forNative: state))
                            }
                            if let backend = adapter.backendStatus { Tag("backend \(backend.rawValue)") }
                            if let repository = adapter.repositoryID { ShortId(repository, kind: "repository id") }
                        }
                    }
                }
            }
        }
        LuunaObservedNote(name: "Component status", observation: luuna.components, origin: luuna.origin)
    }

    // MARK: Link

    @ViewBuilder private var link: some View {
        let available = luuna.isConnected ? luuna.projects.value ?? [] : []
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Link a Luuna project")
                .textRole(.label, lineBox: false)
                .foregroundStyle(Theme.ink)
            Text(
                available.isEmpty
                    ? "Not connected, so the ID is not checked. It is linked to \(luuna.origin.description)."
                    : "Choose one of the projects on \(luuna.origin.description)."
            )
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s2) {
                if available.isEmpty {
                    TextField("Luuna project ID", text: $projectID)
                        .textFieldStyle(.roundedBorder)
                        .font(TextRole.mono.font)
                        .frame(maxWidth: Metrics.measure)
                        .onSubmit(bind)
                } else {
                    Picker("Luuna project", selection: $picked) {
                        Text("Choose a project").tag(String?.none)
                        ForEach(available) { record in
                            Text(verbatim: "\(record.name) · \(record.id)").tag(Optional(record.id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Button("Link", action: bind)
                    .buttonStyle(.primary)
                    .disabled(!projects.canEditAssociations || chosenID.isEmpty)
            }
        }
    }

    private var chosenID: String {
        let id = luuna.isConnected && !(luuna.projects.value ?? []).isEmpty ? picked ?? "" : projectID
        return id.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func bind() {
        guard !chosenID.isEmpty else { return }
        message = projects.bindLuuna(origin: luuna.origin, projectID: chosenID)
        if message == nil { projectID = "" }
    }
}

/// A runtime timestamp as a local date and time, with the runtime's own text as the tooltip; the raw text when it
/// does not parse.
struct LuunaTimeText: View {
    let raw: String

    var body: some View {
        if let date = LuunaTimestamp.date(raw) {
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .help(raw)
                .accessibilityValue(Text(verbatim: raw))
        } else {
            Text(verbatim: raw)
        }
    }
}
