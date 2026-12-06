import AppKit
import DailyCore
import SwiftUI

/// Settings → AI → Runtime, with the Luuna engine chosen: the per-app agent token, pasted from
/// `lu agent token daily-workspace --json` and kept only in the Keychain (`LuunaAgentCredentials`). With `sentinel`,
/// the Sentinel's own token for the read-only `daily-workspace-sentinel` profile (Settings → AI → Sentinel).
struct LuunaAgentTokenRow: View {
    @EnvironmentObject private var model: AppModel
    var sentinel = false

    @State private var newToken = ""
    @State private var isSaved = false
    @State private var message: String?
    @State private var failed = false
    @State private var copied = false

    /// The command that mints this token; the app never runs it.
    var command: String { Self.mintCommand(sentinel: sentinel) }

    static func mintCommand(sentinel: Bool) -> String {
        "~/.local/bin/lu agent token " + (sentinel ? "daily-workspace-sentinel" : "daily-workspace") + " --json"
    }

    private var credentials: LuunaAgentCredentials? {
        sentinel ? model.sentinelEngine.credentials : model.assistant.luunaEngine?.credentials
    }

    var body: some View {
        SettingsRow(
            sentinel ? "Sentinel token" : "Luuna agent token",
            description: sentinel
                ? "Optional. Run the command below in Terminal and paste the token here to run the Sentinel on "
                    + "Luuna's read-only profile; without it the Sentinel runs on this Mac. Kept only in the Keychain."
                : "Run the command below in Terminal and paste the token it prints. Kept only in the Keychain.",
            stacked: true
        ) {
            HStack(spacing: Space.s2) {
                Text(verbatim: command)
                    .font(TextRole.mono.font)
                    .foregroundStyle(Theme.inkMuted)
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy command", action: copyCommand)
                    .buttonStyle(.text)
                    .help("Copy the command that mints this token")
            }
            SecureField("Token", text: $newToken, prompt: Text(isSaved ? "Replace the saved token" : "Agent token"))
                .font(TextRole.mono.font)
                .onSubmit(save)
            HStack(spacing: Space.s2) {
                if let message {
                    if failed {
                        ReasonNote(message, tone: .danger, next: "Check the token, then try again.")
                    } else {
                        Text(message).foregroundStyle(Theme.inkMuted)
                    }
                } else {
                    Text(isSaved ? "Saved" : "Not set").foregroundStyle(Theme.inkMuted)
                }
                Spacer(minLength: Space.s4)
                Button("Remove", action: remove)
                    .buttonStyle(.soft)
                    .disabled(!isSaved)
                Button(isSaved ? "Replace" : "Save", action: save)
                    .buttonStyle(.primary)
                    .disabled(newToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear(perform: refresh)
    }

    private func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = true
    }

    private func refresh() {
        isSaved = (try? credentials?.token()) != nil
        if !sentinel { model.assistantKey.refreshAgentToken() }
    }

    private func save() {
        let trimmed = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let credentials else { return }
        do {
            try credentials.saveToken(trimmed)
            newToken = ""
            failed = false
            message = "The token is saved in the Keychain."
        } catch LuunaAgentCredentials.Failure.malformedToken {
            failed = true
            message = "That isn't a Luuna agent token: it should be 64 hex characters."
        } catch {
            failed = true
            message = "The token could not be saved in the Keychain: \(error.localizedDescription)"
        }
        refresh()
    }

    private func remove() {
        do {
            try credentials?.saveToken("")
            failed = false
            message = "The token was removed from the Keychain."
        } catch {
            failed = true
            message = "The token could not be removed: \(error.localizedDescription)"
        }
        refresh()
    }
}
