import SwiftUI

/// Settings → Permissions → Gmail: the person's own Google OAuth client, then Connect or Disconnect. The client id
/// and secret go straight to the Keychain; the fields are cleared once saved.
struct GmailSettingsSection: View {
    @EnvironmentObject private var gmail: GmailAccount
    @State private var clientID = ""
    @State private var clientSecret = ""

    var body: some View {
        Section {
            LabeledContent {
                StatusBadge(status.label, tone: status.tone)
            } label: {
                Text("Gmail account")
                Text(status.detail).settingsSubtitle()
            }
            if gmail.state == .needsClient || !clientID.isEmpty {
                TextField("OAuth client ID", text: $clientID, prompt: Text("…apps.googleusercontent.com"))
                SecureField("OAuth client secret", text: $clientSecret)
                Button("Save client") {
                    gmail.saveClient(id: clientID, secret: clientSecret)
                    clientID = ""
                    clientSecret = ""
                }
                .buttonStyle(.primary)
                .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty || clientSecret.isEmpty)
            }
            HStack(spacing: Space.s2) {
                switch gmail.state {
                case .needsClient:
                    EmptyView()
                case .signingIn:
                    Button("Cancel sign-in") { gmail.cancelSignIn() }
                        .buttonStyle(.soft)
                case _ where gmail.disconnecting, .connected:
                    Button("Disconnect Gmail", role: .destructive) { gmail.disconnect() }
                        .buttonStyle(.soft)
                case .signedOut, .failed:
                    Button("Connect Gmail…") { Task { await gmail.connect() } }
                        .buttonStyle(.primary)
                }
                if gmail.state != .needsClient, gmail.state != .signingIn {
                    Button("Change client") { clientID = gmail.savedClientID }
                        .buttonStyle(.quiet)
                }
            }
        } header: {
            Text("Gmail")
        } footer: {
            SectionFooter(
                "Sign in with Google in your browser to list unread inbox and starred Gmail messages on the Mail "
                    + "screen and archive, mark read or star them with a key press. Subjects only: bodies are "
                    + "never read, nothing is sent from here, and Gmail data is never given to the Assistant. "
                    + "Create a Desktop app OAuth client in Google Cloud Console with the Gmail API enabled.")
        }
        .onAppear { gmail.reload() }
    }

    private struct Status {
        let label: String
        let tone: Tone
        let detail: String

        init(_ label: String, _ tone: Tone, _ detail: String) {
            self.label = label
            self.tone = tone
            self.detail = detail
        }
    }

    private var status: Status {
        switch gmail.state {
        case .needsClient: return Status("Not set up", .neutral, "Add your Google OAuth client first.")
        case .signedOut: return Status("Not connected", .neutral, "Connect to sign in with Google.")
        case .signingIn: return Status("Waiting for Google", .active, "Finish signing in in your browser.")
        case .connected: return Status("Connected", .success, "The refresh token is in the Keychain.")
        case .failed(let reason): return Status("Not connected", .attention, reason)
        }
    }
}
