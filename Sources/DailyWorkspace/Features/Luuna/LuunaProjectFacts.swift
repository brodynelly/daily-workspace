import DailyCore
import SwiftUI

/// The selected Luuna project's runtime facts, read-only: the connection, the project's identity and repositories,
/// and its component status, each with when it was last observed; values kept from an earlier read are marked
/// stale. Shown in Projects › Notes & context.
struct LuunaProjectFacts: View {
    let binding: LuunaProjectBinding

    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        Panel("Luuna", variant: .subpanel) {
            ObservedSourceLine(status: LuunaStatusWords.connection(luuna))
            bound
        }
    }

    @ViewBuilder private var bound: some View {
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
