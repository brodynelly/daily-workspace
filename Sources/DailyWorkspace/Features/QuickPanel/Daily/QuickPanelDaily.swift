import DailyCore
import Foundation

/// The Quick Panel's Daily screen: today's note and the last week's plus the `00-inbox/` notes, with the selected
/// note rendered beside the list. Editing happens in the popup note editor (`QuickPanelVaultNote`): `a` opens today's
/// note, `f` a new fleeting note and Return the selected note; each saves only on ⌘S, to the exact path it shows.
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

    nonisolated static let inboxFolder = "00-inbox"
    nonisolated static let previewByteLimit = 256 * 1024
    /// The section of today's note where `a` puts the cursor.
    nonisolated static let defaultSection = "Daily Note"

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var unavailable: String?
    @Published private(set) var previewPath: String?
    @Published private(set) var preview: String?
    @Published private(set) var previewNote: String?
    /// The preview's top source line (0-based).
    @Published var previewScroll = 0

    /// Shows a note in the popup editor. Tests replace it so no window opens.
    var presentNote: @MainActor (QuickPanelNoteDocument) -> Void = { QuickPanelNotePopup.present($0) }
    /// Where Reload from Disk keeps the user's text first. Tests replace it.
    var recovery: @MainActor (AppModel) -> RecoveryStoring = { RecoveryStore(folder: $0.directory.recoveryFolder) }
    /// Copy My Version's pasteboard; nil keeps the general pasteboard. Tests replace it.
    var copyText: (@MainActor (String) -> Void)?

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
            previewNote =
                "Today's note doesn't exist yet. Press a to start it from your daily template; ⌘S in the editor saves it."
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

    /// Moves the preview's top source line. Lines are counted as `QuickPanelMarkdownDocument.sourceLines` splits them
    /// (at every LF scalar, so CRLF counts too; `"\r\n"` is one `Character`).
    func scrollPreview(by lines: Int) {
        let total = (preview ?? "").unicodeScalars.reduce(into: 1) { count, scalar in if scalar == "\n" { count += 1 } }
        previewScroll = min(max(0, previewScroll + lines), max(0, total - 1))
    }
}
