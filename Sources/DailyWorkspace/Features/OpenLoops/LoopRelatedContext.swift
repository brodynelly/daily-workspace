import DailyCore
import Foundation

/// What shares words with one local task (`RelatedMatch`): vault notes (read under `VaultScope.standard`), tickets
/// of the Luuna projects that `associations.json` binds (`lu tickets <project> --json`), and today's remaining and
/// upcoming calendar events. Everything here is "related": a lexical hint, never a status, an owner or a link, and
/// nothing is written anywhere.
@MainActor
final class LoopRelatedContext: ObservableObject {
    /// One section's read: not started, under way, read (with what may be missing), or not readable and why.
    enum Read<Value>: Equatable, Sendable where Value: Equatable & Sendable {
        case idle
        case reading
        case read([Value], missing: String?)
        case unavailable(String)
    }

    struct Note: Identifiable, Equatable, Sendable {
        let path: String
        let shared: [String]
        var id: String { path }
        var title: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    }

    struct Ticket: Identifiable, Equatable, Sendable {
        let projectID: String
        let ticketID: String
        let title: String
        /// The ticket's native status, verbatim; nil when Luuna did not say.
        let status: String?
        let shared: [String]
        var id: String { "\(projectID)/\(ticketID)" }
    }

    struct Event: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let start: Date
        let isAllDay: Bool
        let shared: [String]
    }

    @Published private(set) var loopID: String?
    @Published private(set) var terms: [String] = []
    @Published private(set) var notes: Read<Note> = .idle
    /// The vault `notes` were read from. Note paths are relative to it, so they are shown and opened only while
    /// that is still the chosen vault (`notes(in:)`).
    @Published private(set) var notesRoot: URL?
    @Published private(set) var tickets: Read<Ticket> = .idle
    @Published private(set) var events: Read<Event> = .idle

    private var generation = 0
    private struct CachedIndex {
        let root: URL
        let notes: [IndexedNote]
        let complete: Bool
    }
    private var index: CachedIndex?

    /// Forget the cached vault index so the next load reads the vault again.
    func invalidate() { index = nil }

    func clear() {
        generation += 1
        loopID = nil
        terms = []
        notes = .idle
        notesRoot = nil
        tickets = .idle
        events = .idle
    }

    /// Read every section for `loop`. A newer load (another task selected) discards this one's results.
    func load(
        _ loop: OpenLoop, vaultRoot: URL?, bindings: [LuunaProjectBinding], work: LuunaWorkStore,
        upcoming: [AgendaEvent]?
    ) async {
        generation += 1
        let generation = generation
        loopID = loop.id
        terms = RelatedMatch.terms(loop.title)
        events = Self.events(upcoming, terms: terms)
        notes = .reading
        notesRoot = vaultRoot?.standardizedFileURL
        tickets = .reading
        async let noteRead = readNotes(root: vaultRoot)
        async let ticketRead = readTickets(bindings: bindings, work: work)
        let (noteResult, ticketResult) = await (noteRead, ticketRead)
        guard generation == self.generation else { return }
        notes = noteResult
        tickets = ticketResult
    }

    /// The notes read, only when they were read from `root` (the vault chosen now). Results from a previous vault
    /// read as not read yet, so an old relative path never opens in the new vault.
    func notes(in root: URL?) -> Read<Note> {
        guard case .read = notes else { return notes }
        return root?.standardizedFileURL == notesRoot ? notes : .idle
    }

    nonisolated static func events(_ upcoming: [AgendaEvent]?, terms: [String]) -> Read<Event> {
        guard let upcoming else { return .unavailable("Calendar is not allowed, so events were not read.") }
        let hits = RelatedMatch.rank(upcoming, terms: terms, title: \.title, body: { $0.location ?? "" })
        return .read(
            hits.map {
                Event(
                    id: $0.value.id, title: $0.value.title, start: $0.value.start, isAllDay: $0.value.isAllDay,
                    shared: $0.shared)
            }, missing: nil)
    }

    private func readNotes(root: URL?) async -> Read<Note> {
        guard let root else { return .unavailable("No vault is chosen, so notes were not read.") }
        let cached: (notes: [IndexedNote], complete: Bool)
        if let index, index.root == root {
            cached = (index.notes, index.complete)
        } else {
            let scanned = await Task.detached(priority: .userInitiated) {
                VaultIndex.scan(root: root, scope: .standard)
            }.value
            cached = (scanned.notes, scanned.isComplete)
            index = CachedIndex(root: root, notes: scanned.notes, complete: scanned.isComplete)
        }
        let terms = terms
        let hits = await Task.detached(priority: .userInitiated) {
            RelatedMatch.rank(cached.notes, terms: terms, title: \.path, body: \.text)
                .map { Note(path: $0.value.path, shared: $0.shared) }
        }.value
        return .read(hits, missing: cached.complete ? nil : "Some notes could not be read, so matches may be missing.")
    }

    private func readTickets(bindings: [LuunaProjectBinding], work: LuunaWorkStore) async -> Read<Ticket> {
        guard !bindings.isEmpty else {
            return .unavailable("No Luuna project is linked to a project note, so no tickets were read.")
        }
        var candidates: [(projectID: String, record: LuunaTicketRecord)] = []
        var failed: [String] = []
        for binding in bindings {
            do {
                let records = try await work.readTickets(projectID: binding.projectID)
                candidates += records.map { (binding.projectID, $0) }
            } catch let failure as LuunaReadFailure {
                let words = LuunaStatusWords.describe(failure.state, origin: binding.origin).text
                failed.append("\(binding.projectID) (\(words))")
            } catch {
                failed.append(binding.projectID)
            }
        }
        if candidates.isEmpty, failed.count == bindings.count {
            return .unavailable("Tickets could not be read: \(failed.joined(separator: ", ")).")
        }
        let hits = RelatedMatch.rank(candidates, terms: terms, title: \.record.title)
        return .read(
            hits.map {
                Ticket(
                    projectID: $0.value.projectID, ticketID: $0.value.record.id, title: $0.value.record.title,
                    status: $0.value.record.status?.rawValue, shared: $0.shared)
            },
            missing: failed.isEmpty ? nil : "Not read: \(failed.joined(separator: ", ")).")
    }
}
