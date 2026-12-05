import DailyCore
import SwiftUI

/// Projects › Prompts: the project's Beacon prompts (`lu prompts <project> --json`), one row per name and version
/// beside the selected prompt's facts and its other versions. Prompt bodies are not read here. Read-only.
struct PromptsView: View {
    @EnvironmentObject private var knowledge: LuunaKnowledgeStore
    @State private var selection: String?

    var body: some View {
        if let prompts = knowledge.prompts.value, !prompts.isEmpty {
            VStack(spacing: 0) {
                TabDetailSplit {
                    List(selection: $selection) {
                        ForEach(Self.grouped(prompts), id: \.name) { group in
                            Section {
                                ForEach(group.versions) { prompt in
                                    row(prompt).tag(prompt.id)
                                }
                            } header: {
                                Text(verbatim: group.name)
                            }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Prompts")
                } side: {
                    detail(prompts)
                }
                Divider()
                LuunaTabFooter(name: "Prompts", observation: knowledge.prompts)
            }
        } else {
            LuunaTabState(
                name: "Prompts", observation: knowledge.prompts, emptyTitle: "No prompts",
                emptyDescription: "Beacon holds no prompt for this project.", symbol: "text.quote")
        }
    }

    private func row(_ prompt: LuunaPromptRecord) -> some View {
        HStack(spacing: Space.s2) {
            Text(verbatim: "Version \(prompt.version)")
            Spacer(minLength: 0)
            if let hash = prompt.hash { ShortId(hash, kind: "prompt hash") }
        }
        .padding(.vertical, Space.sHalf)
        .accessibilityElement(children: .combine)
    }

    /// Prompts by name in the runtime's order, each name's versions newest first.
    static func grouped(_ prompts: [LuunaPromptRecord]) -> [(name: String, versions: [LuunaPromptRecord])] {
        var order: [String] = []
        var byName: [String: [LuunaPromptRecord]] = [:]
        for prompt in prompts {
            if byName[prompt.name] == nil { order.append(prompt.name) }
            byName[prompt.name, default: []].append(prompt)
        }
        return order.map { name in (name, (byName[name] ?? []).sorted { $0.version > $1.version }) }
    }

    @ViewBuilder private func detail(_ prompts: [LuunaPromptRecord]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                if let id = selection, let prompt = prompts.first(where: { $0.id == id }) {
                    Text(verbatim: prompt.name)
                        .textRole(.sectionTitle, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                    DetailBlock("Version") { Text(verbatim: "\(prompt.version)") }
                    DetailBlock("Hash") {
                        if let hash = prompt.hash {
                            Text(verbatim: hash).font(TextRole.mono.font)
                        } else {
                            Text("Not supplied by Luuna").foregroundStyle(Theme.inkMuted)
                        }
                    }
                    let others = prompts.filter { $0.name == prompt.name && $0.id != prompt.id }
                    if !others.isEmpty {
                        DetailBlock("Other versions") {
                            Text(others.map { "\($0.version)" }.joined(separator: ", "))
                        }
                    }
                    let extra = prompt.rawFields.keys.filter { !["name", "version", "hash"].contains($0) }.sorted()
                    ForEach(extra, id: \.self) { key in
                        DetailBlock(key) { Text(verbatim: JSONText.compact(prompt.rawFields[key])) }
                    }
                    Text("Render a version with lu prompts render to read its body.")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                } else {
                    Text(prompts.count == 1 ? "1 prompt version" : "\(prompts.count) prompt versions")
                        .textRole(.sectionTitle, lineBox: false)
                        .foregroundStyle(Theme.ink)
                    Text("Select a version to see its hash and the name's other versions.")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A native JSON value as short text for a detail line.
enum JSONText {
    static func compact(_ value: JSONValue?) -> String {
        switch value {
        case nil, .null?: return "—"
        case .bool(let flag)?: return flag ? "true" : "false"
        case .number(let number)?: return Int(exactly: number).map(String.init) ?? String(number)
        case .string(let text)?: return text
        case .array, .object:
            guard let value, let data = try? JSONEncoder().encode(value),
                let text = String(data: data, encoding: .utf8)
            else { return "—" }
            return text
        }
    }
}
