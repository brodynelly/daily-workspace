import DailyCore
import Foundation

extension AssistantToolRunner {
    /// The vault write and memory tools, through `workspace`. Results say exactly what happened: applied, or
    /// waiting for Brody's review, never "saved" for a change that is only queued.
    func executeAgentTool(_ tool: AssistantTool, _ args: ToolArguments) async throws -> (String, [ToolCitation]) {
        guard let workspace else {
            throw ToolFailure(
                "\(tool.rawValue) is turned off in Settings → AI → Agent. Answer without it, and say so.")
        }
        switch tool {
        case .createNote:
            let request = VaultChangeRequest.create(path: try args.string("path"), text: try args.requiredText("text"))
            return try await propose(request, summary: args.optionalString("summary"), in: workspace)
        case .editNote:
            let request = VaultChangeRequest.edit(
                path: try args.string("path"), old: try args.requiredText("old_text"),
                new: try args.requiredText("new_text"))
            return try await propose(request, summary: args.optionalString("summary"), in: workspace)
        case .appendToNote:
            let request = VaultChangeRequest.append(path: try args.string("path"), text: try args.requiredText("text"))
            return try await propose(request, summary: args.optionalString("summary"), in: workspace)
        case .capture:
            return try await capture(args, in: workspace)
        case .addUnderHeading:
            let text = try args.requiredText("text")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolFailure("text must not be empty.")
            }
            let path = try args.string("path")
            // Only today's daily note may be created here, from Brody's template; any other note must exist.
            let today = try? await workspace.dailyNote(for: Self.today(now(), timeZone: timeZone()))
            let request = VaultChangeRequest.insert(
                path: path, heading: try args.string("heading"), text: text,
                newNoteText: today.flatMap { Self.samePath($0.path, path) ? $0.newNoteText : nil })
            return try await propose(request, summary: args.optionalString("summary"), in: workspace)
        case .memory:
            let command = try Self.memoryCommand(args)
            let text = try await workspace.memory(command)
            return (text, [])
        default:
            throw ToolFailure("There is no tool named \(tool.rawValue).")
        }
    }

    /// True when two vault-relative paths name the same note (ignoring a leading slash).
    static func samePath(_ first: String, _ second: String) -> Bool {
        func trimmed(_ path: String) -> String { path.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
        return trimmed(first) == trimmed(second)
    }

    /// Timestamped bullets into today's inbox captures note (created on first use) or under the daily note's Log
    /// heading. The time, day and place come from the app, never from the model.
    private func capture(_ args: ToolArguments, in workspace: AgentWorkspace) async throws -> (String, [ToolCitation]) {
        let raw = args.optionalString("destination") ?? VaultCapture.Destination.inbox.rawValue
        guard let destination = VaultCapture.Destination(rawValue: raw) else {
            throw ToolFailure("destination must be inbox or daily.")
        }
        let date = now()
        let zone = timeZone()
        let day = Self.today(date, timeZone: zone)
        guard
            let bullets = VaultCapture.bullets(
                try args.requiredText("text"), time: VaultCapture.time(date, timeZone: zone))
        else {
            throw ToolFailure("text must have 1 to \(VaultCapture.maxItems) non-blank lines.")
        }
        let request: VaultChangeRequest
        switch destination {
        case .inbox:
            let path = VaultCapture.inboxPath(folder: await workspace.inboxFolder(), day: day)
            request = .insert(path: path, heading: nil, text: bullets, newNoteText: VaultCapture.inboxHeader(day: day))
        case .daily:
            let target = try await workspace.dailyNote(for: day)
            request = .insert(
                path: target.path, heading: VaultCapture.dailyHeading, text: bullets, newNoteText: target.newNoteText)
        }
        return try await propose(request, summary: args.optionalString("summary") ?? "Quick capture", in: workspace)
    }

    /// The vault reads that work from file metadata, links or the daily-note settings.
    func executeVaultRead(_ tool: AssistantTool, _ args: ToolArguments) async throws -> (String, [ToolCitation]) {
        switch tool {
        case .getDailyNote:
            var day = Self.today(now(), timeZone: timeZone())
            if let text = args.optionalString("day") {
                guard let parsed = Self.day(from: text) else {
                    throw ToolFailure("day must be a date like 2026-11-12.")
                }
                day = parsed
            }
            let maxBytes = args.integer("max_bytes", default: 20_000, in: AssistantTool.readLimit)
            let note = try await context.dailyNote(day: day, maxBytes: maxBytes)
            return try (Self.encode(note), [ToolCitation(kind: .path, value: note.path)])
        case .listNotes:
            let sort = args.optionalString("sort").flatMap(VaultCatalog.Sort.init(rawValue:)) ?? .recent
            let query = VaultCatalog.Query(
                folder: args.optionalString("folder"), sort: sort,
                modifiedWithinDays: args.optionalInteger("modified_within_days").map {
                    min(max($0, AssistantTool.dayWindow.lowerBound), AssistantTool.dayWindow.upperBound)
                },
                limit: args.integer("limit", default: 20, in: AssistantTool.listLimit))
            let listing = try await context.listNotes(query, now: now())
            return try (Self.encode(listing), listing.notes.map { ToolCitation(kind: .path, value: $0.path) })
        case .getBacklinks:
            let limit = args.integer("limit", default: 20, in: AssistantTool.listLimit)
            let links = try await context.backlinks(path: try args.string("path"), limit: limit)
            return try (Self.encode(links), links.notes.map { ToolCitation(kind: .path, value: $0.path) })
        case .resurfaceNotes:
            let date = now()
            let query = args.optionalString("query")
            let result = try await context.resurface(
                query: query, minAgeDays: args.integer("min_age_days", default: 30, in: AssistantTool.dayWindow),
                limit: args.integer("limit", default: 3, in: AssistantTool.resurfaceLimit), now: date,
                seed: "\(Self.today(date, timeZone: timeZone())) \(query ?? "")")
            return try (Self.encode(result), result.notes.map { ToolCitation(kind: .path, value: $0.path) })
        default:
            throw ToolFailure("There is no tool named \(tool.rawValue).")
        }
    }

    private func propose(
        _ request: VaultChangeRequest, summary: String?, in workspace: AgentWorkspace
    ) async throws -> (String, [ToolCitation]) {
        let outcome = try await workspace.propose(request, summary: summary ?? "", run: run)
        return try (Self.encode(outcome), [ToolCitation(kind: .path, value: outcome.path)])
    }

    static func memoryCommand(_ args: ToolArguments) throws -> AgentMemoryCommand {
        let path = try args.string("path")
        switch try args.string("command") {
        case "view":
            let start = args.optionalInteger("view_start")
            let end = args.optionalInteger("view_end")
            let range = start.map { first in first...max(first, end ?? Int.max) }
            return .view(path: path, range: range)
        case "create":
            return .create(path: path, text: try args.requiredText("file_text"))
        case "str_replace":
            return .replace(path: path, old: try args.requiredText("old_str"), new: args.text("new_str") ?? "")
        case "insert":
            guard let line = args.optionalInteger("insert_line") else {
                throw ToolFailure("insert needs insert_line.")
            }
            return .insert(path: path, line: line, text: try args.requiredText("insert_text"))
        case "delete":
            return .delete(path: path)
        case "rename":
            return .rename(path: path, newPath: try args.string("new_path"))
        default:
            throw ToolFailure("command must be one of: \(AssistantTool.memoryCommands.joined(separator: ", ")).")
        }
    }
}
