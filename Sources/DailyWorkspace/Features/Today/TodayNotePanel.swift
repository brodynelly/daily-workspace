import DailyCore
import SwiftUI

/// Where today's daily note lives, as the resolver says, and whether it exists yet.
enum TodayNoteLocation: Equatable {
    /// The daily-note settings cannot place today's note (for example no folder is configured).
    case refused(reason: String)
    case resolved(path: String, exists: Bool)

    /// Resolve today's note in the current vault. Reads `.obsidian/daily-notes.json` and checks the file exists;
    /// never creates anything.
    @MainActor
    static func current(in model: AppModel, at date: Date = Date()) -> TodayNoteLocation {
        do {
            let path = try model.resolveDailyNote(for: date).path
            guard let vault = model.vaultSession.vault else { return .refused(reason: "Choose a vault first.") }
            return .resolved(path: path, exists: vault.exists(try vault.resolve(relativePath: path)))
        } catch VaultError.dailyNoteFolderUnset {
            // The resolver's own message is the next step; the panel states the fact and shows that step under it.
            return .refused(reason: "No daily-note folder is set, so today's note has nowhere to go.")
        } catch {
            return .refused(reason: error.localizedDescription)
        }
    }
}

/// The first lines of a note, read-only and plain.
struct TodayNotePreview: Equatable {
    static let lineLimit = 40

    let lines: [String]
    let isTruncated: Bool

    init(text: String, limit: Int = Self.lineLimit) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let bodyStart = Frontmatter.split(markdown: normalized)?.bodyStart ?? 0
        var all = Array(normalized.components(separatedBy: "\n").dropFirst(bodyStart))
        if bodyStart > 0 {
            all = Array(all.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty }))
        }
        while all.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { all.removeLast() }
        lines = Array(all.prefix(limit))
        isTruncated = all.count > limit
    }
}

/// Today's note: a short, read-only home preview, its resolved path whole in a quiet status line
/// (and the tooltip), and Open (or Create when it does not exist yet, through `AppModel.openToday(create:)`). With
/// no usable vault it says what is missing and offers the one control that adds it; a refusal from the resolver
/// says why and where to fix it.
struct TodayNotePanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var document: NoteDocument

    /// Where today's note lives; nil while there is no usable vault.
    let location: TodayNoteLocation?
    let vaultState: VaultSession.State
    /// Bumped after a capture so a preview read from disk is read again.
    let revision: Int

    @State private var diskPreview: Result<TodayNotePreview, VaultError>?

    var body: some View {
        TodaySection("Today's note") {
            if case .resolved(_, let exists) = location {
                TodayLink(
                    exists ? "Open note" : "Create note",
                    accessibilityLabel: exists ? "Open today's note" : "Create today's note"
                ) { model.openToday(create: !exists, navigate: true) }
            }
        } content: {
            switch location {
            case nil:
                TodayVaultConnect(state: vaultState)
            case .refused(let reason):
                ReasonNote(reason, tone: .attention, next: "Set where daily notes go in Settings → Vault")
                    .padding(.vertical, Space.s1)
            case .resolved(let path, let exists):
                Group {
                    if exists {
                        preview(path: path)
                    } else {
                        Text("Today's note does not exist yet.")
                            .textRole(.bodySmall, lineBox: false)
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                .padding(.top, Space.s1)
                .help(path)
                pathLine(path)
            }
        }
        .task(id: diskKey) { loadFromDisk() }
    }

    /// The vault-relative path, whole: monospaced, selectable, wrapped rather than cut.
    private func pathLine(_ path: String) -> some View {
        Text(verbatim: path)
            .textRole(.caption, lineBox: false)
            .fontDesign(.monospaced)
            .foregroundStyle(Theme.inkMuted)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .help(path)
            .accessibilityLabel("Path")
            .accessibilityValue(path)
    }

    @ViewBuilder private func preview(path: String) -> some View {
        if document.relativePath == path {
            TodayNotePreviewView(preview: TodayNotePreview(text: document.text, limit: TodayNotePreviewView.lineLimit))
        } else {
            switch diskPreview {
            case .success(let preview): TodayNotePreviewView(preview: preview)
            case .failure(let error):
                ReasonNote(error.localizedDescription, tone: .danger)
            case nil: EmptyView()
            }
        }
    }

    /// Re-read from disk when the day's path changes, after a capture, and when the editor lets go of the note.
    private var diskKey: String {
        guard case .resolved(let path, true) = location, document.relativePath != path else { return "" }
        return "\(path)#\(revision)"
    }

    private func loadFromDisk() {
        guard case .resolved(let path, true) = location, document.relativePath != path,
            let vault = model.vaultSession.vault
        else {
            diskPreview = nil
            return
        }
        do {
            let text = try vault.load(try vault.resolve(relativePath: path)).text
            diskPreview = .success(TodayNotePreview(text: text, limit: TodayNotePreviewView.lineLimit))
        } catch {
            diskPreview = .failure(error as? VaultError ?? .io(error.localizedDescription))
        }
    }
}

/// The preview lines as a reading view: Obsidian syntax made readable (`MarkdownReading`: wiki links by name,
/// embeds named and never loaded, callouts titled, comments dropped), then drawn as block Markdown by the shared
/// `MarkdownBlocksView` in the Playground faces with document-sized headings. Checkbox lines are static glyphs,
/// never tasks, and only web links stay clickable. A note when only the first lines are shown.
private struct TodayNotePreviewView: View {
    static let lineLimit = 8
    let preview: TodayNotePreview

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if preview.lines.isEmpty {
                Text("No note text to preview.")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            } else {
                MarkdownBlocksView(
                    MarkdownReading.readable(preview.lines.joined(separator: "\n")), baseSize: TextRole.body.size + 1,
                    headings: .document, lineSpacing: Space.s1, webLinksOnly: true, typeface: .playground)
                if preview.isTruncated {
                    Text("Showing the first \(Self.lineLimit) lines")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of today's note")
    }
}

/// No usable vault: what is missing, then the one control that adds it. A secondary button: Capture is Today's one
/// accent action.
struct TodayVaultConnect: View {
    @EnvironmentObject private var model: AppModel
    let state: VaultSession.State

    var body: some View {
        EmptyState(title, description: description, systemImage: "folder", tone: tone) {
            Button(AppCommand.chooseVault.title) { model.chooseVault() }.buttonStyle(.secondary)
        }
    }

    private var tone: Tone? {
        switch state {
        case .notConfigured, .available: return nil
        case .needsReauthorization: return .attention
        case .unavailable: return .danger
        }
    }

    private var title: String {
        switch state {
        case .notConfigured, .available: return "No vault selected"
        case .needsReauthorization: return "Vault access needed"
        case .unavailable: return "Vault unavailable"
        }
    }

    private var description: String {
        switch state {
        case .notConfigured, .available:
            return "Choose your Obsidian vault to see today's note. Local tasks and the agenda work without it."
        case .needsReauthorization:
            return "macOS no longer lets the app open the vault. Choose the folder again to restore access."
        case .unavailable(let why): return why
        }
    }
}
