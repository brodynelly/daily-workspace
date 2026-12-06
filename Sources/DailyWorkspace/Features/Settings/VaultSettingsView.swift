import AppKit
import DailyCore
import SwiftUI

struct VaultSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession

    var body: some View {
        SettingsForm {
            Section {
                SettingsPathRow("Folder", value: vaultDescription, monospaced: vaultURL != nil) {
                    if let url = vaultURL {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            .buttonStyle(.soft)
                            .help("Show the vault folder in Finder")
                    }
                    Button(AppCommand.chooseVault.title) { model.chooseVault() }
                        .buttonStyle(.secondary)
                }
            } header: {
                Text("Vault")
            } footer: {
                SectionFooter("The Obsidian vault the app reads and writes. Notes stay plain Markdown.")
            }
            DailyNoteSettings()
            Section {
                SettingsPathRow("Folder", value: model.directory.url.path) {
                    Button("Show in Finder") { NSWorkspace.shared.open(model.directory.url) }
                        .buttonStyle(.soft)
                        .help("Open the app data folder in Finder")
                }
            } header: {
                Text("App data")
            } footer: {
                SectionFooter(
                    "settings.json, tasks.json and recovery copies of notes live here. Your API key stays in the macOS Keychain."
                )
            }
            Section("Syncing") {
                SettingsNote(
                    "To sync, choose a vault inside iCloud Drive, Dropbox, OneDrive, or another synced folder. That service transfers the Markdown files; keep them downloaded on each Mac. External changes are checked every two seconds and when you return to the app, and conflicting edits pause saving and keep recovery copies."
                )
                SettingsNote(
                    "Local tasks and settings stay on this Mac, in the app data folder above. Apple Reminders and Calendar use their Apple accounts. Saved Assistant chats are encrypted on this Mac. Manage saving, retention and deletion in Settings → AI → Agent."
                )
            }
        }
    }

    private var vaultURL: URL? {
        if case .available(let url) = vaultSession.state { return url }
        return nil
    }

    private var vaultDescription: String {
        switch vaultSession.state {
        case .notConfigured: return "None selected"
        case .available(let url): return url.path
        case .needsReauthorization: return "Access needs to be granted again"
        case .unavailable(let why): return why
        }
    }
}

/// A section's explanation under its rows: muted, wrapping, the full width of the section.
struct SectionFooter: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .foregroundStyle(Theme.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where today's note lives: Obsidian's own daily-note settings (read, never changed) or a custom folder and
/// file name, and the path that resolves to today.
private struct DailyNoteSettings: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession

    var body: some View {
        Section {
            Picker(selection: $preferences.dailyNoteSource) {
                Text("Obsidian settings (recommended)").tag(DailyNoteSource.obsidian)
                Text("Custom").tag(DailyNoteSource.custom)
            } label: {
                Text("Location")
                Text("Where the app finds and creates today's note.").settingsSubtitle()
            }
            .pickerStyle(.menu)
            switch preferences.dailyNoteSource {
            case .obsidian: obsidianDetails
            case .custom: customFields
            }
            if todayNote.isPath {
                SettingsPathRow("Today's note", value: todayNote.text)
            } else {
                LabeledContent("Today's note") {
                    Text(todayNote.text)
                        .foregroundStyle(Theme.inkMuted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("Daily note")
        } footer: {
            SectionFooter(dailyNoteCaption)
        }
    }

    @ViewBuilder private var obsidianDetails: some View {
        switch model.obsidianDailyNotes {
        case .success(let settings?)?:
            IdentityValueRow("Folder", value: settings.folder.isEmpty ? "Vault root" : settings.folder)
            IdentityValueRow("Format", value: settings.format)
            IdentityValueRow(
                "Template", value: settings.templatePath ?? "None", monospaced: settings.templatePath != nil)
        case .success(nil)?:
            SettingsNote(
                "This vault has no .obsidian/daily-notes.json, so the Custom folder and file name are used. Daily notes never go in the vault root: set a folder, or a file name with a / in it.",
                systemImage: "info.circle"
            )
        case .failure(let error)?:
            ReasonNote(error.localizedDescription, tone: .danger)
        case nil:
            SettingsNote("Choose a vault to read its Obsidian daily-note settings.", systemImage: "info.circle")
        }
    }

    @ViewBuilder private var customFields: some View {
        TextField(text: $preferences.dailyFolder, prompt: Text("Daily")) {
            Text("Folder").settingsFieldTitle()
        }
        .font(TextRole.mono.font)
        TextField(text: $preferences.dailyFilename, prompt: Text("YYYY-MM-DD")) {
            Text("File name").settingsFieldTitle()
        }
        .font(TextRole.mono.font)
    }

    /// Today's vault-relative path, or why it cannot be resolved.
    private var todayNote: (text: String, isPath: Bool) {
        do {
            if vaultSession.vault == nil && preferences.dailyNoteSource == .custom {
                let path = try preferences.dailyNoteTemplate.relativePath(for: Date())
                try DailyNoteResolver.checkDestination(path)
                return (path, true)
            }
            return (try model.resolveDailyNote(for: Date()).path, true)
        } catch {
            return (error.localizedDescription, false)
        }
    }

    private var dailyNoteCaption: String {
        switch preferences.dailyNoteSource {
        case .obsidian:
            return
                "Read from the vault's Obsidian Daily notes settings, which are never changed. New notes start from the template. Existing files are never renamed or moved."
        case .custom:
            return
                "The folder is used as written. File name tokens (Moment format, as in Obsidian): \(MomentFormat.supportedTokens.joined(separator: " ")). Wrap other letters in [brackets]; use / for subfolders. Folders are created on demand. Existing files are never renamed or moved."
        }
    }
}

/// A short identity (a folder, a format, a template path) as a trailing value: whole, selectable, and its tooltip.
struct IdentityValueRow: View {
    let title: String
    let value: String
    var monospaced = true

    init(_ title: String, value: String, monospaced: Bool = true) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        LabeledContent(title) {
            Text(verbatim: value)
                .font(monospaced ? TextRole.mono.font : nil)
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .help(value)
        }
    }
}
