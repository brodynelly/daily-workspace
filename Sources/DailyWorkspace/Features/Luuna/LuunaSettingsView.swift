import DailyCore
import SwiftUI

/// Settings → Luuna: the runtime origin and bearer token. Connect validates the origin (HTTP loopback only) before
/// anything is saved or sent, keeps the token in the Keychain, and reconnects. The status line is green only for a
/// live, authenticated connection.
struct LuunaSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var luuna: LuunaStore
    @State private var origin = ""
    @State private var token = ""
    @State private var message: String?

    var body: some View {
        SettingsForm {
            Section {
                ObservedSourceLine(status: LuunaStatusWords.connection(luuna))
                if let notice = model.luunaSettingsNotice {
                    ReasonNote(notice, tone: .attention)
                }
                TextField(text: $origin, prompt: Text(LuunaOrigin.standard.description)) {
                    Text("Runtime URL").settingsFieldTitle()
                    Text("The address of a Luuna runtime already running on this Mac.").settingsFieldSubtitle()
                }
                .font(TextRole.mono.font)
                .onSubmit(connect)
                SecureField(text: $token, prompt: Text("Bearer token")) {
                    Text("Token")
                    Text(
                        luuna.hasToken
                            ? "A token is saved for this runtime. Leave empty to keep it."
                            : "The runtime's private LUUNA_API_TOKEN, which Luuna mints and saves on first launch."
                    )
                    .settingsSubtitle()
                }
                .onSubmit(connect)
                HStack(spacing: Space.s2) {
                    if let message { ReasonNote(message, tone: .danger) }
                    Spacer(minLength: Space.s4)
                    // Keep removal available even without an active token: an unmatched legacy
                    // credential may still need clearing from the Keychain.
                    Button("Remove token", action: removeToken)
                        .buttonStyle(.soft)
                    Button("Connect", action: connect).buttonStyle(.primary)
                }
            } header: {
                Text("Connection")
            } footer: {
                SectionFooter(
                    "Only loopback runtimes are accepted. Each runtime URL keeps its own token in the macOS Keychain.")
            }
        }
        .onAppear { origin = luuna.origin.description }
    }

    private func connect() {
        message = Self.connect(model, origin: origin, token: token)
        if message == nil { token = "" }
    }

    private func removeToken() {
        message = model.connectLuuna(origin: luuna.origin.description, token: "")
    }

    /// Validates and saves through `AppModel.connectLuuna`. An empty token field keeps the token saved for that
    /// runtime URL. Returns why it was refused; a non-loopback origin is refused before anything is saved.
    static func connect(_ model: AppModel, origin: String, token: String) -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.connectLuuna(origin: origin, token: trimmed.isEmpty ? nil : trimmed)
    }
}
