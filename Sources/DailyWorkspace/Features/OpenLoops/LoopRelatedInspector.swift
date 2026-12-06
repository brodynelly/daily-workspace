import DailyCore
import SwiftUI

/// Open Loops › Related, in the window inspector: notes, Luuna tickets and events that share words with the selected
/// local task. Every item is labelled "related" with the words it shares, and a ticket's status is shown as Luuna
/// wrote it beside the ticket, never as the task's. A source that could not be read says so; it is never "none".
struct LoopRelatedInspector: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var loops: OpenLoopsStore
    @EnvironmentObject private var projects: ProjectsStore
    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var vaultSession: VaultSession
    @StateObject private var context = LoopRelatedContext()

    private var loop: OpenLoop? {
        navigation.relatedLoop.flatMap { id in loops.loops.first { $0.id == id && $0.authority == .local } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                HStack {
                    Text("Related")
                        .textRole(.sectionTitle, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if loop != nil {
                        RowIconButton(symbol: "arrow.clockwise", label: "Read related items again") {
                            context.invalidate()
                            Task { await load() }
                        }
                    }
                }
                if let loop {
                    VStack(alignment: .leading, spacing: Space.s1Half) {
                        Text(verbatim: loop.title)
                            .textRole(.bodyStrong, lineBox: false)
                            .foregroundStyle(Theme.ink)
                        Text(
                            context.terms.isEmpty
                                ? "This task has no words long enough to match."
                                : "Items that share at least \(RelatedMatch.required(for: context.terms)) of: "
                                    + context.terms.joined(separator: ", ") + ". Related is a hint, not a status."
                        )
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Hairline()
                    section("Notes", context.notes(in: vaultRoot)) { note in
                        RelatedInspectorRowButton(help: "Open \(note.path) in Notes") {
                            // Paths are relative to the vault they were read from; never open one in another.
                            guard context.notes(in: vaultRoot) != .idle else { return }
                            model.openNote(note.path)
                        } content: {
                            row(note.title, detail: note.path, shared: note.shared, symbol: "doc.text")
                        }
                    }
                    Hairline()
                    section("Luuna tickets", context.tickets) { ticket in
                        row(
                            ticket.title, detail: "\(ticket.projectID) · \(ticket.ticketID)", shared: ticket.shared,
                            symbol: "rectangle.split.3x1"
                        ) {
                            // The ticket's own status, as Luuna wrote it; never the task's.
                            if let status = ticket.status {
                                HStack(spacing: Space.s1) {
                                    Text("Status in Luuna")
                                        .textRole(.caption, lineBox: false)
                                        .foregroundStyle(Theme.inkMuted)
                                    StatusBadge(
                                        status,
                                        tone: LuunaStatusWords.tone(forNative: LuunaNativeValue(rawValue: status)))
                                }
                            }
                        }
                    }
                    Hairline()
                    section("Events", context.events) { event in
                        row(
                            event.title,
                            detail: event.isAllDay
                                ? event.start.formatted(.dateTime.weekday().month().day()) + ", all day"
                                : event.start.formatted(.dateTime.weekday().month().day().hour().minute()),
                            shared: event.shared, symbol: "calendar")
                    }
                } else {
                    Text("Select a local task to see notes, tickets and events that share its words.")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.surface)
        // The title and the vault are part of the identity: renaming the task or choosing another vault reads its
        // related items again.
        .task(id: LoadKey(loopID: loop?.id, title: loop?.title, vaultRoot: vaultRoot)) { await load() }
    }

    private struct LoadKey: Equatable {
        let loopID: String?
        let title: String?
        let vaultRoot: URL?
    }

    private var vaultRoot: URL? { vaultSession.vault?.root.standardizedFileURL }

    private func load() async {
        guard let loop else {
            context.clear()
            return
        }
        let bindings = Array(
            Set(projects.associations.compactMap(\.luuna).filter { $0.origin == luuna.origin })
        ).sorted { $0.projectID < $1.projectID }
        await context.load(
            loop, vaultRoot: vaultRoot, bindings: bindings, work: model.luunaWork,
            upcoming: calendar.upcomingEvents())
    }

    @ViewBuilder
    private func section<Value: Identifiable & Equatable & Sendable, Row: View>(
        _ title: String, _ read: LoopRelatedContext.Read<Value>, @ViewBuilder row: @escaping (Value) -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text(title)
                .textRole(.label, lineBox: false)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            switch read {
            case .idle, .reading:
                Text("Reading…").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
            case .unavailable(let reason):
                ReasonNote(reason, tone: .attention)
            case .read(let values, let missing):
                if values.isEmpty {
                    Text("Nothing shares enough words.")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                ForEach(values) { row($0) }
                if let missing { ReasonNote(missing, tone: .attention) }
            }
        }
    }

    /// One related item: its kind's icon, title, where it is, the words it shares, then any extra line.
    private func row(
        _ title: String, detail: String, shared: [String], symbol: String,
        @ViewBuilder extra: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: symbol)
                .iconRole(.caption)
                .foregroundStyle(Theme.inkMuted)
                .frame(width: Metrics.iconSize)
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(verbatim: title)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(verbatim: detail)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: "Shares " + shared.joined(separator: ", "))
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                extra()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Related: a hint, not a status"))
    }
}

/// Clickable inspector row with subtle Apps SDK UI hover fill.
private struct RelatedInspectorRowButton<Content: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, Space.s2)
                .padding(.vertical, Space.s1Half)
                .surface(hovered ? Theme.softFill : .clear, radius: Radius.md)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -Space.s2)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help(help)
    }
}
