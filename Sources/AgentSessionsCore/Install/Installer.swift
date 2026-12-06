import CryptoKit
import Darwin
import Foundation

/// One file `agentctl install`/`uninstall` would change. `before`/`after` are the whole file text;
/// nil means the file is absent.
public struct InstallChange: Equatable, Sendable {
    public var agent: AgentKind
    public var path: URL
    public var before: String?
    public var after: String?
    public var note: String?

    public var changes: Bool { before != after }
}

public enum InstallError: Error, Equatable, CustomStringConvertible, Sendable {
    /// The file is a symlink: writing would land somewhere else.
    case symlink(String)
    /// A file we didn't write is already at the adapter's path.
    case foreignFile(String)
    /// Another writer changed or created the target after this plan read it.
    case fileChanged(String)
    case invalid(String, String)

    public var description: String {
        switch self {
        case .symlink(let path): "refusing to write through the symlink \(path)"
        case .foreignFile(let path): "\(path) exists and wasn't written by agentctl; leaving it alone"
        case .fileChanged(let path): "\(path) changed after planning; rerun to see the current diff"
        case .invalid(let path, let reason): "\(path): \(reason)"
        }
    }
}

/// What `agentctl install` writes for each agent, and how it undoes it.
///
/// Every apply keeps the file's pre-install bytes in `<state>/install/` and records hashes in a
/// manifest. Uninstall restores those exact bytes when nothing else has changed the file since;
/// otherwise it removes only this system's entries (JSON hooks) or its own adapter file.
public struct Installer {
    public let paths: AgentPaths

    public init(paths: AgentPaths) { self.paths = paths }

    public var agentctl: String { paths.home.appendingPathComponent(".local/bin/agentctl").path }
    var installDirectory: URL { paths.stateDirectory.appendingPathComponent("install", isDirectory: true) }
    var manifestURL: URL { installDirectory.appendingPathComponent("manifest.json") }

    public static let claudeHooks: [HookSpec] = [
        "SessionStart", "PermissionRequest", "PostToolUse", "Notification", "Stop", "StopFailure", "SessionEnd",
    ].map { event in
        HookSpec(
            event: event, matcher: event == "Notification" ? "permission_prompt|elicitation_dialog" : nil,
            extra: ["async": .bool(true)])
    }

    /// Codex rejects unknown event names, so these are exactly the variants its binary accepts.
    public static let codexHooks: [HookSpec] = [
        "SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd",
    ].map { HookSpec(event: $0, extra: ["timeout": .int(5)]) }

    public func target(_ agent: AgentKind) -> URL {
        switch agent {
        case .claude: paths.claudeSettings
        case .codex: paths.codexHooks
        case .pi: paths.piExtensions.appendingPathComponent("agent-sessions.ts")
        case .omp: paths.home.appendingPathComponent(".omp/agent/extensions/agent-sessions.ts")
        case .opencode: paths.openCodePlugins.appendingPathComponent("agent-sessions.ts")
        }
    }

    // MARK: Plans

    public func planInstall(_ agent: AgentKind) throws -> InstallChange {
        let path = target(agent)
        let before = try read(path)
        let after: String
        switch agent {
        case .claude:
            after = try json(path) {
                try JSONHooksEditor(command: "\(agentctl) hook claude").install(Self.claudeHooks, into: before)
            }
        case .codex:
            after = try json(path) {
                try JSONHooksEditor(command: "\(agentctl) hook codex").install(Self.codexHooks, into: before)
            }
        case .pi, .omp:
            after = AdapterSources.extensionSource(agent: agent, agentctl: agentctl)
        case .opencode:
            after = AdapterSources.openCodeSource(agentctl: agentctl)
        }
        if [.pi, .omp, .opencode].contains(agent), let before, !before.contains(AdapterSources.marker) {
            throw InstallError.foreignFile(path.path)
        }
        return InstallChange(agent: agent, path: path, before: before, after: after, note: note(agent))
    }

    public func planUninstall(_ agent: AgentKind) throws -> InstallChange {
        let path = target(agent)
        let before = try read(path)
        guard let current = before else { return InstallChange(agent: agent, path: path, before: nil, after: nil) }
        if let entry = manifest()[path.path], entry.backupIsCurrent != false, entry.afterHash == Self.hash(current) {
            let original = try entry.backup.map { try String(contentsOf: URL(fileURLWithPath: $0), encoding: .utf8) }
            return InstallChange(
                agent: agent, path: path, before: current, after: original,
                note: "restores the file exactly as it was before install")
        }
        let after: String?
        switch agent {
        case .claude, .codex:
            after = try json(path) { try JSONHooksEditor(command: "").uninstall(from: current) }
        case .pi, .omp, .opencode:
            after = current.contains(AdapterSources.marker) ? nil : current
        }
        return InstallChange(
            agent: agent, path: path, before: current, after: after,
            note: "the file changed since install, so only agentctl's entries are removed")
    }

    func note(_ agent: AgentKind) -> String? {
        switch agent {
        case .codex: "Codex runs new hooks only after you approve them: open Codex and run /hooks"
        case .claude: "Claude Code reloads settings.json, so running sessions pick these up too"
        case .pi, .omp: "Running sessions load it on /reload or their next start"
        case .opencode: "Restart OpenCode (its background service) to load it"
        }
    }

    // MARK: Apply

    /// Writes one planned change with a backup and a manifest entry. A no-op change writes nothing.
    public func apply(_ change: InstallChange, installing: Bool, nowMs: Int64) throws {
        guard change.changes else { return }
        try requireCurrentFile(for: change)
        try AgentStore.prepareDirectory(installDirectory)
        var entries = manifest()
        if installing, entries[change.path.path] == nil {
            let backup = try change.before.map { text -> String in
                let url = installDirectory.appendingPathComponent("\(change.agent.rawValue)-\(nowMs).bak")
                try write(text, to: url, mode: 0o600)
                return url.path
            }
            entries[change.path.path] = ManifestEntry(agent: change.agent.rawValue, backup: backup, afterHash: "")
        } else if installing, let entry = entries[change.path.path], entry.afterHash != Self.hash(change.before ?? "") {
            // The file changed since the last install, so the backup no longer holds what the person has now:
            // from here on, uninstall removes only agentctl's entries.
            entries[change.path.path]?.backupIsCurrent = false
        }
        if let after = change.after {
            try FileManager.default.createDirectory(
                at: change.path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(after, to: change.path, mode: existingMode(change.path) ?? 0o644) {
                try requireCurrentFile(for: change)
            }
            if installing { entries[change.path.path]?.afterHash = Self.hash(after) }
        } else {
            try requireCurrentFile(for: change)
            try FileManager.default.removeItem(at: change.path)
        }
        if !installing { entries[change.path.path] = nil }
        try saveManifest(entries)
    }

    // MARK: Files

    struct ManifestEntry: Codable, Equatable {
        var agent: String
        /// Pre-install bytes, or nil when the file didn't exist.
        var backup: String?
        var afterHash: String
        /// False once the file was edited between installs, so restoring the backup would lose those edits.
        /// Missing (older manifests) means current.
        var backupIsCurrent: Bool?
    }

    func manifest() -> [String: ManifestEntry] {
        guard let data = FileManager.default.contents(atPath: manifestURL.path),
            let entries = try? JSONDecoder().decode([String: ManifestEntry].self, from: data)
        else { return [:] }
        return entries
    }

    func saveManifest(_ entries: [String: ManifestEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try write(String(bytes: try encoder.encode(entries), encoding: .utf8) ?? "{}", to: manifestURL, mode: 0o600)
    }

    func read(_ url: URL) throws -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        guard (info.st_mode & S_IFMT) != S_IFLNK else { throw InstallError.symlink(url.path) }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw InstallError.invalid(url.path, "not readable as UTF-8")
        }
        return text
    }

    private func json(_ path: URL, _ body: () throws -> String) throws -> String {
        do { return try body() } catch let error as JSONHooksEditorError {
            throw InstallError.invalid(path.path, "not a JSON object with a hooks object (\(error))")
        }
    }

    private func requireCurrentFile(for change: InstallChange) throws {
        let current = try read(change.path)
        switch (current, change.before) {
        case (nil, nil): return
        case (let current?, let before?) where current.utf8.elementsEqual(before.utf8): return
        default: throw InstallError.fileChanged(change.path.path)
        }
    }

    private func existingMode(_ url: URL) -> mode_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & 0o777 : nil
    }

    /// Atomic: a temporary file in the same folder, then rename(2).
    private func write(_ text: String, to url: URL, mode: mode_t, validate: () throws -> Void = {}) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).agentctl-\(getpid())")
        try Data(text.utf8).write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        chmod(temporary.path, mode)
        try validate()
        guard rename(temporary.path, url.path) == 0 else {
            throw InstallError.invalid(url.path, "could not replace the file")
        }
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension InstallChange {
    /// A unified diff of the change from `/usr/bin/diff -u`.
    public func unifiedDiff() -> String {
        guard changes else { return "" }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentctl-diff-\(getpid())-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)) != nil
        else { return "(could not prepare a diff)\n" }
        let old = folder.appendingPathComponent("before")
        let new = folder.appendingPathComponent("after")
        FileManager.default.createFile(atPath: old.path, contents: Data((before ?? "").utf8))
        FileManager.default.createFile(atPath: new.path, contents: Data((after ?? "").utf8))
        let argv = [
            "/usr/bin/diff", "-u", "-L", before == nil ? "/dev/null" : path.path,
            "-L", after == nil ? "/dev/null" : path.path, old.path, new.path,
        ]
        guard let output = ChildProcess.run(argv, timeout: 5, maxBytes: 4 << 20) else { return "(diff failed)\n" }
        return String(bytes: output.data, encoding: .utf8) ?? ""
    }
}
