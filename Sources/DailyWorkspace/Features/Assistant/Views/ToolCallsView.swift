import SwiftUI

/// An answer's lookups behind a quiet disclosure: the count of lookups and of things cited, then each lookup.
/// `accessory` sits at the trailing end of the disclosure's row (an answer's More menu).
struct ToolCallsDisclosure<Accessory: View>: View {
    let calls: [AssistantToolCall]
    @ViewBuilder var accessory: Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Bool
    @State private var hovered = false

    init(calls: [AssistantToolCall], expanded: Bool = false, @ViewBuilder accessory: () -> Accessory) {
        self.calls = calls
        self.accessory = accessory()
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .center, spacing: Space.s2) {
                Button {
                    withAnimation(Motion.stateChange(reduceMotion: reduceMotion)) { expanded.toggle() }
                } label: {
                    HStack(spacing: Space.s1Half) {
                        Image(systemName: "chevron.right")
                            .iconRole(.disclosure)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .accessibilityHidden(true)
                        Text(summary).textRole(.caption, lineBox: false)
                    }
                    .foregroundStyle(hovered ? Theme.ink : Theme.inkMuted)
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, Space.s1)
                    .background(Capsule(style: .continuous).fill(hovered ? Theme.softFill : .clear))
                    .padding(.leading, -Space.s2)
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
                .help(expanded ? "Hide the lookups behind this answer" : "Show the lookups behind this answer")
                .accessibilityLabel(Text(summary))
                .accessibilityValue(Text(expanded ? "Expanded" : "Collapsed"))
                Spacer(minLength: 0)
                accessory
            }
            if expanded { ToolCallList(calls: calls, live: false) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        let cited = ToolCitation.unique(calls.flatMap(\.citations)).count
        let lookups = calls.count == 1 ? "1 lookup" : "\(calls.count) lookups"
        let failed = calls.filter(\.isError).count
        var parts = [lookups, cited == 1 ? "1 cited source" : "\(cited) cited sources"]
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ")
    }
}

extension ToolCallsDisclosure where Accessory == EmptyView {
    init(calls: [AssistantToolCall], expanded: Bool = false) {
        self.init(calls: calls, expanded: expanded) { EmptyView() }
    }
}

/// Each lookup: the tool, its arguments verbatim, why it failed, and the record IDs and paths it returned.
/// `live` (while the turn runs) is compact: a lookup with no result yet shows as running, and finished ones
/// show how much they returned; the full list follows in the finished answer.
struct ToolCallList: View {
    let calls: [AssistantToolCall]
    var live = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(calls.enumerated()), id: \.element.id) { index, call in
                if index > 0 { Hairline() }
                ToolCallRow(call: call, live: live)
            }
        }
        .padding(.leading, Space.s3)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.separator).frame(width: Metrics.borderWidth).accessibilityHidden(true)
        }
    }
}

private struct ToolCallRow: View {
    let call: AssistantToolCall
    let live: Bool

    private var running: Bool { live && !call.isError && call.citations.isEmpty }
    /// Record IDs first, then paths, each once.
    private var citations: [ToolCitation] {
        let unique = ToolCitation.unique(call.citations)
        return unique.filter { $0.kind == .record } + unique.filter { $0.kind == .path }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1Half) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(verbatim: call.name)
                    .font(TextRole.mono.font)
                    .foregroundStyle(Theme.ink)
                Text(verbatim: call.arguments)
                    .font(TextRole.monoCaption.font)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                if running {
                    StatusBadge("running", tone: .active)
                } else if call.isError {
                    StatusBadge("failed", tone: .danger)
                } else if live {
                    Text(citations.count == 1 ? "1 to cite" : "\(citations.count) to cite")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            if let message = call.errorMessage {
                ReasonNote(message, tone: .danger)
            } else if !live, citations.isEmpty {
                Text("Returned nothing to cite.")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
            if !live, !citations.isEmpty {
                VStack(alignment: .leading, spacing: Space.s1) {
                    ForEach(citations, id: \.self) { CitationRow(citation: $0) }
                }
            }
        }
        .padding(.vertical, live ? Space.s1Half : Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One cited path (mono, never truncated, with Open for notes) or record ID (`ShortId`, copyable).
struct CitationRow: View {
    let citation: ToolCitation

    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            switch citation.kind {
            case .path:
                Image(systemName: "doc.text")
                    .iconRole(.caption)
                    .foregroundStyle(Theme.inkMuted)
                    .accessibilityHidden(true)
                Text(verbatim: citation.value)
                    .font(TextRole.monoCaption.font)
                    .foregroundStyle(Theme.inkBody)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                if Self.opensInNotes(citation.value) {
                    Button("Open") { model.openNote(citation.value) }
                        .buttonStyle(.workspace(.quiet, size: .small))
                        .help("Open \(citation.value) in Notes")
                }
            case .record:
                Image(systemName: "number")
                    .iconRole(.caption)
                    .foregroundStyle(Theme.inkMuted)
                    .accessibilityHidden(true)
                ShortId(citation.value, kind: "record ID")
                Spacer(minLength: 0)
            }
        }
    }

    /// Only Markdown paths open in Notes; record IDs are shown separately.
    static func opensInNotes(_ path: String) -> Bool {
        VaultReadPolicy.noteExtensions.contains((path as NSString).pathExtension.lowercased())
    }
}
