import Foundation

/// One hook this system installs: an event, an optional matcher, and extra fields on the hook entry
/// (Claude: `"async": true`; Codex: `"timeout": 5`).
public struct HookSpec: Equatable, Sendable {
    public var event: String
    public var matcher: String?
    public var extra: [String: JSONScalar]

    public init(event: String, matcher: String? = nil, extra: [String: JSONScalar] = [:]) {
        self.event = event
        self.matcher = matcher
        self.extra = extra
    }
}

public enum JSONScalar: Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case string(String)

    var value: Any {
        switch self {
        case .bool(let flag): flag
        case .int(let number): number
        case .string(let text): text
        }
    }
}

public enum JSONHooksEditorError: Error, Equatable, Sendable {
    case invalidJSON
    case notAnObject
    case hooksNotAnObject
    case eventNotAnArray(String)
}

/// Adds or removes this system's entries in the `hooks` member of a Claude `settings.json` or a Codex
/// `hooks.json`, by splicing text: every existing byte is kept, including other hooks, their key
/// order and the file's formatting. New groups go after existing ones, so the index-keyed trust
/// Codex records for each existing hook (`<file>:<event>:<group>:<hook>`) still matches it.
/// Our entries are the ones whose command contains `marker`; anything else (Rex's SessionStart hook)
/// stays.
public struct JSONHooksEditor {
    public let command: String
    public let marker: String

    public init(command: String, marker: String = "agentctl hook") {
        self.command = command
        self.marker = marker
    }

    /// Returns the new file text. Running it on its own output returns that output unchanged.
    public func install(_ specs: [HookSpec], into text: String?) throws -> String {
        var document = try JSONDocument(text ?? "{}\n")
        for spec in specs {
            let root = try document.root()
            guard let hooksIndex = root.index(of: "hooks") else {
                document.appendMember("hooks", [spec.event: [group(spec)]], to: root)
                continue
            }
            let hooks = root.children[hooksIndex]
            guard hooks.kind == .object else { throw JSONHooksEditorError.hooksNotAnObject }
            guard let eventIndex = hooks.index(of: spec.event) else {
                document.appendMember(spec.event, [group(spec)], to: hooks)
                continue
            }
            let groups = hooks.children[eventIndex]
            guard groups.kind == .array else { throw JSONHooksEditorError.eventNotAnArray(spec.event) }
            let installed = groups.children.contains { node in
                (Self.entries(document.value(of: node)) ?? []).contains { isOurs($0) }
            }
            if !installed { document.append(group(spec), to: groups) }
        }
        return document.text
    }

    /// Removes only our entries. A group left with none is removed, and so is an event, or the whole
    /// `hooks` member, left empty by this removal; one that was already empty stays.
    public func uninstall(from text: String) throws -> String {
        var document = try JSONDocument(text)
        var emptied = Set<String>()
        while let removal = try nextRemoval(in: document, emptied: &emptied) {
            document.remove(child: removal.child, of: removal.container)
        }
        let root = try document.root()
        if !emptied.isEmpty, let hooksIndex = root.index(of: "hooks"), root.children[hooksIndex].children.isEmpty {
            document.remove(child: hooksIndex, of: root)
        }
        return document.text
    }

    func group(_ spec: HookSpec) -> [String: Any] {
        var entry: [String: Any] = ["type": "command", "command": command]
        for (key, value) in spec.extra { entry[key] = value.value }
        var group: [String: Any] = ["hooks": [entry]]
        if let matcher = spec.matcher { group["matcher"] = matcher }
        return group
    }

    func isOurs(_ entry: Any) -> Bool {
        ((entry as? [String: Any])?["command"] as? String)?.contains(marker) == true
    }

    static func entries(_ group: Any?) -> [Any]? { (group as? [String: Any])?["hooks"] as? [Any] }

    private struct Removal {
        var container: JSONNode
        var child: Int
    }

    private func nextRemoval(in document: JSONDocument, emptied: inout Set<String>) throws -> Removal? {
        let root = try document.root()
        guard let hooksIndex = root.index(of: "hooks") else { return nil }
        let hooks = root.children[hooksIndex]
        guard hooks.kind == .object else { throw JSONHooksEditorError.hooksNotAnObject }
        for (eventIndex, groups) in hooks.children.enumerated() where groups.kind == .array {
            let event = hooks.keys[eventIndex]
            if groups.children.isEmpty, emptied.contains(event) {
                return Removal(container: hooks, child: eventIndex)
            }
            if let removal = removal(in: groups, document: document) {
                emptied.insert(event)
                return removal
            }
        }
        return nil
    }

    /// Our whole group when it holds only our entries, else our first entry inside a shared group.
    private func removal(in groups: JSONNode, document: JSONDocument) -> Removal? {
        for (groupIndex, group) in groups.children.enumerated() where group.kind == .object {
            guard let entriesIndex = group.index(of: "hooks"), group.children[entriesIndex].kind == .array else {
                continue
            }
            let entries = group.children[entriesIndex]
            let ours = entries.children.indices.filter { isOurs(document.value(of: entries.children[$0]) as Any) }
            guard let first = ours.first else { continue }
            if ours.count == entries.children.count { return Removal(container: groups, child: groupIndex) }
            return Removal(container: entries, child: first)
        }
        return nil
    }
}
