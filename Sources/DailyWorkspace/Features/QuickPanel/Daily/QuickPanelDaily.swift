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
    /// The section of today's note where `a` puts the cursor.
    nonisolated static let defaultSection = "Daily Note"

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var unavailable: String?
    @Published private(set) var previewPath: String?
    @Published private(set) var preview: String? {
        didSet {
            previewLineCount = (preview ?? "").unicodeScalars.reduce(into: 1) { count, scalar in
                if scalar == "\n" { count += 1 }
            }
        }
    }
    @Published private(set) var previewNote: String?
    /// The preview's top source line (0-based).
    @Published var previewScroll = 0
    private var previewLineCount = 1
    private(set) var previewTask: Task<Void, Never>?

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
        var listedPaths: Set<String> = []
        let calendar = Calendar.current
        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let title = offset == 0 ? "Today" : offset == 1 ? "Yesterday" : date.formatted(.dateTime.weekday(.wide))
            do {
                let path = try model.resolveDailyNote(for: date).path
                let exists = vault.exists(try vault.resolve(relativePath: path))
                guard offset == 0 || exists else { continue }
                guard listedPaths.insert(path).inserted else { continue }
                found.append(
                    .init(id: path, title: title, detail: path, kind: .daily(isToday: offset == 0), exists: exists))
            } catch  where offset == 0 {
                unavailable = "Today's note has no place: \(error.localizedDescription)"
            } catch { continue }
        }
        found += Self.inboxEntries(root: vault.root, now: now).filter { listedPaths.insert($0.id).inserted }
        entries = found
    }

    /// Reads one listed note for the preview pane. The open editor's text wins over disk so unsaved edits show.
    /// - Parameter reload: false when only the selection may have changed (the Daily view's selection task): a note
    ///   already shown or being read is left alone, so that task never cancels and repeats the controller's read.
    func loadPreview(_ entry: Entry?, model: AppModel, reload: Bool = true) {
        if !reload, let entry, entry.exists, entry.id == previewPath,
            preview != nil || previewTask.map({ !$0.isCancelled }) == true
        {
            if let openEditor = editorPreview(for: entry.id, model: model) {
                cancelPreview()
                showPreview(openEditor)
            }
            return
        }
        cancelPreview()
        previewScroll = 0
        previewPath = entry?.id
        preview = nil
        guard let entry else {
            previewNote = unavailable ?? "Nothing selected"
            return
        }
        guard entry.exists else {
            previewNote =
                "Today's note doesn't exist yet. Press a to start it from your daily template; ⌘S in the editor saves it."
            return
        }
        if let openEditor = editorPreview(for: entry.id, model: model) { return showPreview(openEditor) }
        guard let root = model.vaultSession.vault?.root else {
            previewNote = model.vaultSession.state.statusDetail
            return
        }
        showPreview(.loading)
        let path = entry.id
        previewTask = Task { [weak self, weak model] in
            guard !Task.isCancelled else { return }
            let state = await Task.detached(priority: .userInitiated) {
                QuickPanelMarkdownFile.readVaultNote(path: path, root: root)
            }.value
            guard !Task.isCancelled, let self, let model, model.vaultSession.vault?.root == root else { return }
            showPreview(editorPreview(for: path, model: model) ?? state)
        }
    }

    private func editorPreview(for path: String, model: AppModel) -> QuickPanelMarkdownFile.State? {
        guard model.document.relativePath == path else { return nil }
        let text = model.document.text
        let size = text.utf8.count
        return size > QuickPanelMarkdownFile.maxBytes ? .tooLarge(bytes: size) : .text(text)
    }

    func cancelPreview() {
        previewTask?.cancel()
        previewTask = nil
    }

    private func showPreview(_ state: QuickPanelMarkdownFile.State) {
        switch state {
        case .text(let text):
            preview = text
            previewNote = nil
        case .empty:
            preview = ""
            previewNote = nil
        default:
            preview = nil
            previewNote = state.message
        }
    }

    /// Moves the preview's top source line. Lines are counted as `QuickPanelMarkdownDocument.sourceLines` splits them
    /// (at every LF scalar, so CRLF counts too; `"\r\n"` is one `Character`).
    func scrollPreview(by lines: Int) {
        previewScroll = min(max(0, previewScroll + lines), previewLineCount - 1)
    }
}
