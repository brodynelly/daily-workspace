import DailyCore
import Foundation

/// The Quick Panel's Daily screen: today's note and the last week's plus the `00-inbox/` notes, with a composer
/// that adds to them. Every save is shown as an exact path and text first and runs only on `y`/Return. A line goes
/// under a chosen `##` section of today's note through `VaultNoteReview` (snapshot-checked), or through
/// `AppModel.capture(_:to: .note)` when today's note does not exist yet; a fleeting note is a user-named new
/// `00-inbox/*.md` (owner-approved T00 row B).
@MainActor
final class QuickPanelDaily: ObservableObject {
    enum Kind: Equatable {
        case daily(isToday: Bool)
        case inbox
    }

    struct Entry: Identifiable, Equatable {
        /// Vault-relative path.
        let id: String
        let title: String
        let detail: String
        let kind: Kind
        let exists: Bool
    }

    enum Destination: String, CaseIterable {
        case today, fleeting

        var title: String {
            switch self {
            case .today: "Add to today's note"
            case .fleeting: "New fleeting note in 00-inbox"
            }
        }
    }

    /// The exact change waiting for `y`.
    struct Review {
        let destination: Destination
        let path: String
        /// The text that will be appended, or the whole new note.
        let added: String
        let body: String
        let note: String
        let vaultReview: VaultNoteReview?
        /// For a note that doesn't exist yet: the vault it was reviewed in, so confirming can't save elsewhere.
        var vaultRoot: URL?
    }

    nonisolated static let inboxFolder = "00-inbox"
    nonisolated static let previewByteLimit = 256 * 1024
    nonisolated static let endOfNote = "End of note"
    nonisolated static let defaultSection = "Daily Note"

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var unavailable: String?
    @Published private(set) var previewPath: String?
    @Published private(set) var preview: String?
    @Published private(set) var previewNote: String?
    @Published var previewScroll = 0
    @Published private(set) var composing: Destination?
    @Published var title = ""
    @Published var body = ""
    /// Fleeting notes have a title and a body; Tab moves between them.
    @Published var editingTitle = false
    @Published private(set) var review: Review?
    @Published private(set) var status: String?
    @Published private(set) var statusIsError = false
    /// Today's `##` sections plus "End of note"; empty until today's note exists. Tab picks one while composing.
    @Published private(set) var sections: [String] = []
    @Published var sectionIndex = 0

    var section: String? { sections.indices.contains(sectionIndex) ? sections[sectionIndex] : nil }

    var todayPath: String? { entries.first { $0.kind == .daily(isToday: true) }?.id }
    var isTyping: Bool { composing != nil && review == nil }

    var rows: [QuickPanelDataRow] {
        entries.map { entry in
            let group: String
            switch entry.kind {
            case .daily: group = "Daily notes"
            case .inbox: group = "Inbox"
            }
            return QuickPanelDataRow(
                id: "daily:\(entry.id)", title: entry.title, detail: entry.detail, group: group,
                badge: entry.exists ? "" : "missing")
        }
    }

    func entry(forRowID id: String) -> Entry? {
        guard id.hasPrefix("daily:") else { return nil }
        let path = String(id.dropFirst("daily:".count))
        return entries.first { $0.id == path }
    }

    // MARK: Loading

    func load(model: AppModel, now: Date = Date()) {
        guard case .available = model.vaultSession.state, let vault = model.vaultSession.vault else {
            entries = []
            unavailable = "Choose and authorize your Obsidian vault in Daily Workspace Settings → Vault."
            return
        }
        unavailable = nil
        var found: [Entry] = []
        let calendar = Calendar.current
        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let title = offset == 0 ? "Today" : offset == 1 ? "Yesterday" : date.formatted(.dateTime.weekday(.wide))
            do {
                let path = try model.resolveDailyNote(for: date).path
                let exists = vault.exists(try vault.resolve(relativePath: path))
                guard offset == 0 || exists else { continue }
                found.append(
                    .init(id: path, title: title, detail: path, kind: .daily(isToday: offset == 0), exists: exists))
            } catch  where offset == 0 {
                unavailable = "Today's note has no place: \(error.localizedDescription)"
            } catch { continue }
        }
        found += Self.inboxEntries(root: vault.root, now: now)
        entries = found
        loadSections(vault: vault)
    }

    private func loadSections(vault: NoteVault) {
        let previous = section
        guard let path = todayPath, entries.first?.exists == true,
            let allowed = try? VaultReadPolicy.resolve(path, root: vault.root, scope: .standard),
            let text = try? vault.load(allowed.url).text
        else {
            sections = []
            sectionIndex = 0
            return
        }
        sections = Self.sections(in: text) + [Self.endOfNote]
        sectionIndex =
            sections.firstIndex(of: previous ?? "") ?? sections.firstIndex(of: Self.defaultSection) ?? 0
    }

    func cycleSection() {
        guard !sections.isEmpty else { return }
        sectionIndex = (sectionIndex + 1) % sections.count
    }

    /// Reads one listed note for the preview pane. The open editor's text wins over disk so unsaved edits show.
    func loadPreview(_ entry: Entry?, model: AppModel) {
        previewScroll = 0
        previewPath = entry?.id
        guard let entry else {
            preview = nil
            previewNote = unavailable ?? "Nothing selected"
            return
        }
        guard entry.exists else {
            preview = nil
            previewNote = "Today's note doesn't exist yet. a creates it from your daily template and adds your line."
            return
        }
        if model.document.relativePath == entry.id {
            preview = model.document.text
            previewNote = nil
            return
        }
        do {
            guard let vault = model.vaultSession.vault else { throw VaultError.missing }
            let allowed = try VaultReadPolicy.resolve(entry.id, root: vault.root, scope: .standard)
            let text = try vault.load(allowed.url).text
            preview = text.utf8.count > Self.previewByteLimit ? String(text.prefix(Self.previewByteLimit)) : text
            previewNote = nil
        } catch {
            preview = nil
            previewNote = error.localizedDescription
        }
    }

    func scrollPreview(by lines: Int) {
        let total = (preview ?? "").reduce(into: 1) { count, character in if character == "\n" { count += 1 } }
        previewScroll = min(max(0, previewScroll + lines), max(0, total - 1))
    }

    // MARK: Composing

    func begin(_ destination: Destination) {
        if composing != destination {
            title = ""
            body = ""
        }
        composing = destination
        editingTitle = destination == .fleeting && title.isEmpty
        review = nil
        status = nil
    }

    /// Escape: from the review back to editing, then out of the composer (the draft is kept until the next one).
    func cancel() {
        if review != nil {
            review = nil
        } else {
            composing = nil
        }
    }

    func prepareReview(model: AppModel, now: Date = Date()) {
        guard let destination = composing else { return }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch destination {
            case .today:
                guard !text.isEmpty else { throw VaultError.io("Type what to add to today's note.") }
                review = try reviewToday(text, model: model, now: now)
            case .fleeting:
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let slug = Self.slug(name) else { throw VaultError.io("Give the note a title with letters.") }
                let path = "\(Self.inboxFolder)/\(slug).md"
                let daily = try? model.resolveDailyNote(for: now).path
                let note = Self.fleetingNote(title: name, body: text, dailyPath: daily, now: now)
                let prepared = try VaultNoteReview.prepare(
                    model: model, path: path, draft: note, mode: .replace, requirement: .new)
                review = Review(
                    destination: destination, path: path, added: prepared.after, body: text,
                    note: "New note; it must not exist yet", vaultReview: prepared)
            }
            status = nil
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    /// Today's note: under the chosen section when it exists (a full, snapshot-checked replacement of exactly the
    /// text read), otherwise the Today screen's own capture, which creates it from the daily template.
    private func reviewToday(_ text: String, model: AppModel, now: Date) throws -> Review {
        let path = try model.resolveDailyNote(for: now).path
        let item = Self.listItem(text)
        guard let vault = model.vaultSession.vault else { throw VaultError.missing }
        // The exclusion policy decides before anything in today's note is read.
        let allowed = try VaultReadPolicy.resolve(path, root: vault.root, scope: .standard)
        guard vault.exists(allowed.url), let section else {
            return Review(
                destination: .today, path: path, added: "- \(text)", body: text,
                note: "Creates today's note from your template, then adds this at the end", vaultReview: nil,
                vaultRoot: vault.root.standardizedFileURL)
        }
        let original = try vault.load(allowed.url).text
        guard let after = Self.inserting(item, under: section, in: original) else {
            throw VaultError.io("Today's note no longer has a “\(section)” section. Press r to re-read it.")
        }
        let prepared = try VaultNoteReview.prepare(
            model: model, path: path, draft: after, mode: .replace, requirement: .existing)
        guard prepared.before == original else { throw VaultError.conflict }
        return Review(
            destination: .today, path: path, added: item, body: text,
            note: section == Self.endOfNote ? "At the end of today's note" : "Under ## \(section)",
            vaultReview: prepared)
    }

    /// Saves the reviewed change. Returns the saved path, or nil with the draft kept and the reason shown.
    @discardableResult
    func confirm(model: AppModel) -> String? {
        guard let review else { return nil }
        self.review = nil
        if let prepared = review.vaultReview {
            do {
                try prepared.commit(model: model)
            } catch {
                show("Not saved: \(error.localizedDescription) Your text is kept.", error: true)
                return nil
            }
        } else {
            if let why = Self.creationDrift(review, model: model) {
                show("Not saved: \(why) Press a to review it again. Your text is kept.", error: true)
                return nil
            }
            switch model.capture(review.body, to: .note) {
            case .captured: break
            case .rejected(let why):
                show("Not saved: \(why) Your text is kept.", error: true)
                return nil
            }
        }
        composing = nil
        title = ""
        body = ""
        show("Saved to \(review.path)")
        load(model: model)
        return review.path
    }

    private func show(_ message: String, error: Bool = false) {
        status = message
        statusIsError = error
    }
}

extension QuickPanelDaily {
    /// Why a reviewed new daily note can no longer be created where it was reviewed: the day, the vault or the
    /// daily-note settings changed, or the note appeared meanwhile. Nil when the destination is unchanged.
    private static func creationDrift(_ review: Review, model: AppModel) -> String? {
        guard let vault = model.vaultSession.vault, vault.root.standardizedFileURL == review.vaultRoot else {
            return "The vault changed since the review."
        }
        guard let path = try? model.resolveDailyNote(for: Date()).path, path == review.path else {
            return "Today's note is no longer \(review.path)."
        }
        guard let url = try? vault.resolve(relativePath: path), !vault.exists(url) else {
            return "\(review.path) exists now."
        }
        return nil
    }
}
