import AgentSessionsCore
import DailyCore
import Foundation

// The Sentinel's snapshot builder (docs/SENTINEL.md): the app's adapters mapped to plain values for the detectors.
// Read-only. Every area gets an explicit source state, and an area that could not be read is `.unavailable`, never
// empty. Mail, Gmail and Org are never read here. Vault content is read only under `VaultScope.standard`, off the main
// actor, and stays on this Mac.
extension AppModel {
    /// Days of daily notes read for `commitments.loose-end`, besides today's.
    static let sentinelLookbackDays = 14
    /// Past this many Luuna projects, tickets are not read and Luuna counts as not checked.
    static let sentinelProjectLimit = 25

    @MainActor func makeSentinelSnapshot() async -> SentinelSnapshot {
        var snapshot = SentinelSnapshot(now: Date(), calendar: .current)
        await addSentinelVault(to: &snapshot)
        addSentinelCalendar(to: &snapshot)
        await addSentinelLuuna(to: &snapshot)
        // Reminders only refresh on activation otherwise; this never asks for access and never touches Mail or Gmail.
        await reminders.refresh()
        addSentinelLoops(to: &snapshot)
        await addSentinelSessions(to: &snapshot)
        addSentinelReviewQueue(to: &snapshot)
        return snapshot
    }

    // MARK: Vault: today's note, recent daily notes and the inbox

    private func addSentinelVault(to snapshot: inout SentinelSnapshot) async {
        guard let root = vaultSession.vault?.root else {
            snapshot.markSentinel([.dailyNote, .commitments, .inbox], unavailable: "No vault is chosen.")
            return
        }
        let calendar = snapshot.calendar
        let now = snapshot.now
        var found: [SentinelDailyPath] = []
        do {
            for offset in 0...Self.sentinelLookbackDays {
                let date = calendar.date(byAdding: .day, value: -offset, to: now) ?? now
                let path = try resolveDailyNote(for: date).path
                found.append(SentinelDailyPath(day: calendar.startOfDay(for: date), path: path))
            }
        } catch {
            snapshot.markSentinel([.dailyNote, .commitments], unavailable: "Daily note paths could not be worked out.")
            found = []
        }
        let days = found
        let heading = QuickPanelDaily.defaultSection
        let read = await Task.detached(priority: .utility) {
            Self.readSentinelVault(root: root, days: days, heading: heading)
        }.value
        if !days.isEmpty {
            snapshot.dailyNote = read.dailyNote
            let dailyState: SentinelSnapshot.SourceState =
                read.dailyNote == nil ? .unavailable(read.dailyNoteProblem) : .available
            snapshot.sources[.dailyNote] = dailyState
            snapshot.recentDailyNotes = read.dailyTexts
            let commitmentsState: SentinelSnapshot.SourceState =
                read.lookbackProblem.map { SentinelSnapshot.SourceState.unavailable($0) } ?? .available
            snapshot.sources[.commitments] = commitmentsState
        }
        snapshot.inboxNotes = read.inboxNotes
        if let problem = read.inboxProblem {
            snapshot.sources[.inbox] = .unavailable(problem)
        } else {
            snapshot.sources[.inbox] = .available
        }
    }

    /// Reads today's note, the recent daily notes that exist and the inbox listing. Never on the main actor.
    nonisolated private static func readSentinelVault(
        root: URL, days: [SentinelDailyPath], heading: String
    ) -> SentinelVaultRead {
        var read = SentinelVaultRead()
        for (index, day) in days.enumerated() {
            let isToday = index == 0
            switch readSentinelNote(day.path, root: root) {
            case .text(let text):
                if isToday {
                    let empty = SentinelDailySection.isEmpty(text, heading: heading)
                    read.dailyNote = SentinelSnapshot.DailyNote(path: day.path, exists: true, dailySectionEmpty: empty)
                }
                read.dailyTexts.append(SentinelSnapshot.DailyText(path: day.path, date: day.day, text: text))
            case .missing:
                if isToday {
                    read.dailyNote = SentinelSnapshot.DailyNote(path: day.path, exists: false, dailySectionEmpty: true)
                }
            case .refused(let problem):
                if isToday { read.dailyNoteProblem = problem }
                // A promise followed up in a note that could not be read would look like a loose end.
                read.lookbackProblem = read.lookbackProblem ?? problem
            }
        }
        let inbox = QuickPanelDaily.inboxFolder
        let traversal = VaultScope.standard.traverse(root: root, subpath: inbox, maxDepth: 1)
        if traversal.isComplete {
            read.inboxNotes = traversal.files.compactMap { file in
                file.modified.map { SentinelSnapshot.Note(path: file.path, modified: $0) }
            }
        } else {
            read.inboxProblem = "\(inbox) could not be listed in full."
        }
        return read
    }

    /// One note's text under the Assistant's read policy (scope, symbolic links, nested repositories, UTF-8).
    nonisolated private static func readSentinelNote(_ path: String, root: URL) -> SentinelNoteRead {
        let allowed: VaultReadPolicy.Allowed
        do {
            allowed = try VaultReadPolicy.resolve(path, root: root, scope: .standard)
        } catch {
            return .refused("\(path) is outside what the Sentinel may read.")
        }
        let vault = NoteVault(root: root)
        guard vault.exists(allowed.url) else { return .missing }
        do {
            return .text(try vault.load(allowed.url).text)
        } catch {
            return .refused("\(path) could not be read.")
        }
    }

    // MARK: Calendar

    /// Today's events that have not ended and tomorrow's, read-only. Nil from the service means no access.
    private func addSentinelCalendar(to snapshot: inout SentinelSnapshot) {
        guard let events = calendar.upcomingEvents(days: 1, at: snapshot.now, calendar: snapshot.calendar) else {
            snapshot.sources[.calendar] = .unavailable("Calendar access is not allowed.")
            return
        }
        let notes = snapshot
        snapshot.events = events.map { event in
            SentinelSnapshot.Event(
                id: event.id, title: event.title, start: event.start, end: event.end, isAllDay: event.isAllDay,
                notePath: Self.sentinelNote(mentioning: event.title, in: notes))
        }
        snapshot.sources[.calendar] = .available
    }

    /// The note linked to an event. Calendar events carry no note link, so this is the most recent daily note whose
    /// text names the event, or an inbox note whose file name does. Titles shorter than 4 characters link nothing.
    nonisolated static func sentinelNote(mentioning title: String, in snapshot: SentinelSnapshot) -> String? {
        let name = title.lowercased().trimmingCharacters(in: .whitespaces)
        guard name.count >= 4 else { return nil }
        let daily = snapshot.recentDailyNotes.filter { $0.text.lowercased().contains(name) }
        if let latest = daily.max(by: { $0.date < $1.date }) { return latest.path }
        let slug = name.replacingOccurrences(of: " ", with: "-")
        let inbox = snapshot.inboxNotes.first { note in
            let file = note.path.lowercased()
            return file.contains(name) || file.contains(slug)
        }
        return inbox?.path
    }
}

// MARK: - Luuna, tasks, agent sessions and the review queue

extension AppModel {
    /// Health from the runtime (`.runtime`), then tickets read fresh for every runtime project through the work
    /// store's reader (`.luuna`, `.projects`). Health and ticket coverage are separate areas, so an unhealthy runtime
    /// can report itself without its tickets' findings being taken as resolved.
    private func addSentinelLuuna(to snapshot: inout SentinelSnapshot) async {
        if !luunaCredentialLoading { await luuna.refresh() }
        guard luuna.health.state.isSuccess, let health = luuna.health.value else {
            snapshot.markSentinel([.runtime, .luuna, .projects], unavailable: "The Luuna runtime could not be read.")
            return
        }
        let ok = health.status == "ok"
        snapshot.runtimeHealth = SentinelSnapshot.RuntimeHealth(ok: ok, detail: health.status)
        snapshot.sources[.runtime] = .available
        guard ok else {
            snapshot.markSentinel([.luuna, .projects], unavailable: "The Luuna runtime is not healthy.")
            return
        }
        switch await readSentinelTickets() {
        case .failed(let problem):
            snapshot.markSentinel([.luuna, .projects], unavailable: problem)
        case .read(let records, let tickets):
            snapshot.tickets = tickets
            snapshot.projects = records.map { sentinelProject($0, tickets: tickets) }
            snapshot.sources[.luuna] = .available
            let hubsRead = projects.hubs?.state.isReadable == true && projects.associationsStatus == .loaded
            let projectsState: SentinelSnapshot.SourceState =
                hubsRead ? .available : .unavailable("Project hubs could not be read.")
            snapshot.sources[.projects] = projectsState
        }
    }

    /// Every project's tickets, or why they were not all read. Past `sentinelProjectLimit` projects nothing counts
    /// as checked, so findings of projects left out are never taken as resolved. A connection that changed during
    /// the reads (another origin or token) discards them, as the work store does.
    private func readSentinelTickets() async -> SentinelTicketRead {
        guard luuna.projects.state.isSuccess, let records = luuna.projects.value,
            let connection = luunaWork.currentConnection, connection.origin == luuna.origin
        else { return .failed("Luuna projects could not be read.") }
        guard records.count <= Self.sentinelProjectLimit else {
            return .failed("More than \(Self.sentinelProjectLimit) Luuna projects; tickets were not checked.")
        }
        var tickets: [SentinelSnapshot.Ticket] = []
        for record in records {
            do {
                tickets += try await luunaWork.ticketReader.tickets(record.id, connection).map(Self.sentinelTicket)
            } catch {
                return .failed("Tickets of \(record.id) could not be read.")
            }
        }
        guard luunaWork.currentConnection == connection, luuna.origin == connection.origin else {
            return .failed("The Luuna connection changed while tickets were read.")
        }
        return .read(records, tickets)
    }

    /// The runtime omits `status` for an open ticket (Missions' default, Luuna ADR 0082), so a missing status is
    /// `open`; every other status word is kept verbatim.
    nonisolated static func sentinelTicket(_ record: LuunaTicketRecord) -> SentinelSnapshot.Ticket {
        SentinelSnapshot.Ticket(
            id: record.id, projectID: record.projectID, title: record.title,
            status: record.status?.rawValue ?? "open", updatedAt: record.updatedAt.flatMap(sentinelDate),
            revision: record.revision)
    }

    /// An RFC 3339 time as the runtime writes it, with or without fractional seconds.
    nonisolated static func sentinelDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// A runtime project with its explicitly associated hub note (never inferred from names) and ticket counts.
    private func sentinelProject(_ record: LuunaProjectRecord, tickets: [SentinelSnapshot.Ticket])
        -> SentinelSnapshot.Project
    {
        let binding = LuunaProjectBinding(origin: luuna.origin, projectID: record.id)
        let hubPath = projects.associations.first { $0.luuna == binding }?.hubPath
        let hub = hubPath.flatMap { path in projects.hubs?.value.first { $0.path == path } }
        let own = tickets.filter { $0.projectID == record.id }
        return SentinelSnapshot.Project(
            id: record.id, title: record.name, hubPath: hub?.path, hubModified: hub?.modified,
            readyCount: own.filter { $0.status == "open" }.count,
            inProgressCount: own.filter { $0.status == "in_progress" }.count)
    }

    /// Local tasks and Reminders only; Mail and Gmail loops never reach the Sentinel. Done items are left out, and
    /// each source is its own area, available only when its latest read succeeded.
    private func addSentinelLoops(to snapshot: inout SentinelSnapshot) {
        let feeds = [
            SentinelLoopFeed(authority: .local, source: .task, area: .tasks, problem: "Tasks could not be read."),
            SentinelLoopFeed(
                authority: .reminders, source: .reminder, area: .reminders, problem: "Reminders could not be read."),
        ]
        for feed in feeds {
            guard let observation = openLoops.observations[feed.authority], observation.state.isReadable else {
                snapshot.sources[feed.area] = .unavailable(feed.problem)
                continue
            }
            snapshot.sources[feed.area] = .available
            let source = feed.source
            let calendar = snapshot.calendar
            snapshot.loops += observation.value.filter { !$0.isDoneInSource }.map { loop in
                let due = loop.deadline.flatMap { $0.instant ?? $0.localDay.date(in: calendar) }
                return SentinelSnapshot.Loop(id: loop.id, source: source, title: loop.title, due: due)
            }
        }
    }

    /// Sessions waiting for the person, from the agent session store (read-only). The title names the agent and
    /// its folder, never the session's own title, which is never stored.
    private func addSentinelSessions(to snapshot: inout SentinelSnapshot) async {
        let loaded = await Task.detached(priority: .utility) {
            AgentSessionsSnapshot.load(paths: AgentPaths(), terminals: nil, includeUsage: false)
        }.value
        guard loaded.storeStatus == .available else {
            snapshot.sources[.agentSessions] = .unavailable("The agent session store could not be read.")
            return
        }
        snapshot.sessions = loaded.sessions.filter { $0.state == .attention }.map { session in
            let folder = session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
            let title = folder.map { "\(session.agent.label) in \($0)" } ?? "A \(session.agent.label) session"
            let since = Date(timeIntervalSince1970: TimeInterval(session.lastActivityMs) / 1_000)
            return SentinelSnapshot.Session(id: session.id, title: title, attentionSince: since)
        }
        snapshot.sources[.agentSessions] = .available
    }

    private func addSentinelReviewQueue(to snapshot: inout SentinelSnapshot) {
        guard vaultChanges.storageError == nil else {
            snapshot.sources[.reviewQueue] = .unavailable("The review queue could not be read.")
            return
        }
        snapshot.pendingChanges = vaultChanges.pending.map { change in
            SentinelSnapshot.PendingChange(id: change.id.uuidString, path: change.path, proposedAt: change.createdAt)
        }
        snapshot.sources[.reviewQueue] = .available
    }
}

extension SentinelSnapshot {
    mutating func markSentinel(_ areas: [SentinelArea], unavailable reason: String) {
        for area in areas { sources[area] = .unavailable(reason) }
    }
}

private struct SentinelDailyPath: Sendable {
    var day: Date
    var path: String
}

private struct SentinelVaultRead: Sendable {
    var dailyNote: SentinelSnapshot.DailyNote?
    var dailyNoteProblem = "Today's note could not be read."
    var dailyTexts: [SentinelSnapshot.DailyText] = []
    var inboxNotes: [SentinelSnapshot.Note] = []
    var inboxProblem: String?
    /// Why a daily note in the lookback could not be read, which leaves commitments unavailable.
    var lookbackProblem: String?
}

private enum SentinelTicketRead {
    case read([LuunaProjectRecord], [SentinelSnapshot.Ticket])
    case failed(String)
}

private struct SentinelLoopFeed {
    var authority: LoopAuthority
    var source: SentinelLoopSource
    var area: SentinelArea
    var problem: String
}

private enum SentinelNoteRead {
    case text(String)
    case missing
    case refused(String)
}
