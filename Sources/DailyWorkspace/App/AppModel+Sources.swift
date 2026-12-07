import Combine
import DailyCore
import Foundation

// The federated, read-only sources: Open Loops, Projects and Luuna. They refresh on app activation and on a vault
// change (no polling), and every store discards results that arrive for an earlier vault, refresh or connection.
extension AppModel {
    /// Text for a new daily note: the configured Obsidian template rendered for `date` when it can be read,
    /// otherwise the plain date header. The template file is only read, never written.
    static func newDailyNoteText(for resolution: DailyNoteResolution, in vault: NoteVault, date: Date) -> String {
        let dailyNoteHeader = "# \(LocalDay(date))\n\n"
        guard let templatePath = resolution.templatePath else { return dailyNoteHeader }
        do {
            guard let body = try ObsidianDailyNotes.readTemplate(at: templatePath, in: vault) else {
                Log.notes.notice("Daily-note template not found at \(templatePath, privacy: .private)")
                return dailyNoteHeader
            }
            return ObsidianDailyNotes.render(template: body, title: resolution.title, date: date)
        } catch {
            Log.notes.error(
                "Daily-note template could not be read: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            return dailyNoteHeader
        }
    }

    /// Re-read Reminders and opted-in Mail open loops, project hubs and Luuna.
    func refreshSources() {
        Task { await openLoops.refresh() }
        Task { await projects.refresh() }
        guard !luunaCredentialLoading else { return }
        Task { await luuna.refresh() }
        Task { await luunaWork.refreshGlobalHome() }
        Task { await luunaWork.refresh() }
        Task { await luunaKnowledge.refresh() }
    }

    /// Point the vault readers at the current vault and track Mail consent. Preference publishers emit before the
    /// stored property changes, so use the value they deliver to clear private rows synchronously on opt-out.
    func observeVault(refreshNow: Bool) {
        applyVaultRoot(vaultSession.vault?.root)
        openLoops.setMailEnabled(preferences.mailEnabled)
        if refreshNow { refreshSources() }
        luunaWorkSubscription = projects.$selectedLuuna
            .removeDuplicates()
            .sink { [weak self] binding in
                guard let self else { return }
                bindLuunaWork(binding)
            }
        vaultSubscription = vaultSession.$state
            .map { state -> URL? in
                if case .available(let url) = state { return url }
                return nil
            }
            .combineLatest(preferences.$mailEnabled)
            .dropFirst()
            .removeDuplicates { earlier, later in
                earlier.0?.standardizedFileURL == later.0?.standardizedFileURL && earlier.1 == later.1
            }
            .sink { [weak self] root, mailEnabled in
                guard let self else { return }
                let vaultChanged = root?.standardizedFileURL != openLoops.vaultRoot?.standardizedFileURL
                applyVaultRoot(root)
                let consentChanged = openLoops.mailEnabled != mailEnabled
                openLoops.setMailEnabled(mailEnabled)
                if vaultChanged {
                    refreshSources()
                } else if consentChanged && mailEnabled {
                    Task { await self.openLoops.refreshMail() }
                }
            }
    }

    private func applyVaultRoot(_ root: URL?) {
        openLoops.setVaultRoot(root)
        projects.setVaultRoot(root)
        vaultChanges.reconcile()
    }

    /// A binding is explicit and authority-scoped: an ID from another origin must never be queried here.
    private func bindLuunaWork(_ binding: LuunaProjectBinding?) {
        let projectID = binding.flatMap { $0.origin == luuna.origin ? $0.projectID : nil }
        luunaWork.connect(origin: luuna.origin, token: luunaWorkToken, projectID: projectID)
        luunaKnowledge.connect(origin: luuna.origin, token: luunaWorkToken, projectID: projectID)
        if projectID != nil {
            Task { await luunaWork.refresh() }
            Task { await luunaKnowledge.refresh() }
        }
    }

    // MARK: Luuna

    /// Validate and save a Luuna runtime origin and token, then reconnect. `token` nil keeps the token saved for
    /// that origin; an empty token removes it from the Keychain. Returns why it was refused, or nil once saved and
    /// reconnected. Nothing is saved for an origin that is not an HTTP loopback address.
    func connectLuuna(origin text: String, token: String?) -> String? {
        let origin: LuunaOrigin
        do {
            origin = try LuunaOrigin(validating: text)
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "That is not a valid runtime URL."
        }
        let savedToken: String?
        switch luunaSettings.save(origin: origin, token: token) {
        case .success(let token): savedToken = token
        case .failure(let failure): return failure.message
        }
        luunaCredentialGeneration += 1
        luunaCredentialLoading = false
        luunaSettingsNotice = nil
        Self.logMissingLuunaToken(savedToken, origin: origin)
        luuna.connect(origin: origin, token: savedToken)
        luunaWorkToken = savedToken
        bindLuunaWork(projects.selectedLuuna)
        Task { await luunaWork.refreshGlobalHome() }
        Task { await luuna.refresh() }
        return nil
    }

    /// A Keychain service may wait for its security daemon even with interaction disabled. Never
    /// let that wait block the app's main window or private control socket during cold launch.
    func loadLuunaCredentialsInBackground(for saved: LuunaSettings.Saved) {
        let keys = luunaSettings.keys
        let origin = saved.origin
        let originIsSaved = saved.originIsSaved
        let generation = luunaCredentialGeneration
        Task.detached { [weak self] in
            let token: String?
            let notice: String?
            do {
                let read = try LuunaSettings.token(
                    for: LuunaSettings.Saved(origin: origin, originIsSaved: originIsSaved), keys: keys)
                token = read.token
                notice = read.unmatched ? LuunaSettings.unmatchedTokenNotice : nil
            } catch {
                token = nil
                notice = "The Luuna token could not be read from the Keychain."
                Log.luuna.error("Luuna token could not be read: \(Log.code(error), privacy: .public)")
            }
            await self?.applyLuunaCredentialLoad(token: token, notice: notice, origin: origin, generation: generation)
        }
    }

    /// Without a token the app makes no `lu` calls, so the Debug Log would otherwise stay silent. Logged once per
    /// connection change (launch credential load or a save); names only the origin, never a token.
    static func logMissingLuunaToken(_ token: String?, origin: LuunaOrigin) {
        guard token?.isEmpty ?? true else { return }
        Log.luuna.notice("Luuna: no token saved for \(origin.description, privacy: .public)")
    }

    private func applyLuunaCredentialLoad(
        token: String?, notice: String?, origin: LuunaOrigin, generation: Int
    ) {
        guard luunaCredentialGeneration == generation else { return }
        luunaCredentialLoading = false
        if let notice {
            luunaSettingsNotice = [luunaSettingsNotice, notice].compactMap { $0 }.joined(separator: " ")
        }
        Self.logMissingLuunaToken(token, origin: origin)
        luuna.connect(origin: origin, token: token)
        luunaWorkToken = token
        bindLuunaWork(projects.selectedLuuna)
        Task { await luuna.refresh() }
        Task { await luunaWork.refreshGlobalHome() }
        Task { await luunaWork.refresh() }
        Task { await luunaKnowledge.refresh() }
    }
}

/// The saved Luuna connection: the origin in `luuna-host.json` (app folder) and one bearer token per origin in the
/// Keychain (`account(for:)`). The token is never written to a file.
struct LuunaSettings {
    struct Saved {
        var origin: LuunaOrigin
        var token: String?
        /// Something the user should know: a host file moved aside or unreadable, or an unreadable token.
        var notice: String?
        /// True only when `origin` was read from `luuna-host.json`. Only then does the token kept before tokens
        /// were keyed by origin belong to it; a missing, corrupt or unreadable file leaves that token unmatched.
        var originIsSaved = false
    }

    struct Failure: Error {
        let message: String
    }

    /// Shown while the token kept before tokens were keyed by origin has no saved runtime URL to belong to.
    static let unmatchedTokenNotice = "The saved Luuna token could not be matched to a runtime URL. Enter it again."
    /// Quarantine for an unmatched old token until a successful save or removal. Never used as a runtime token.
    static let unmatchedAccount = "unmatched"

    let host: LuunaHostAccessStore
    /// The Luuna Keychain service. Its own account holds the single token kept before tokens were keyed by origin,
    /// which belongs to the origin saved in `luuna-host.json`, if any; `save` moves it out first.
    let keys: AccountKeyStore

    init(directory: WorkspaceDirectory, keys: AccountKeyStore) {
        host = LuunaHostAccessStore(directory: directory)
        self.keys = keys
    }

    /// The Keychain account that holds `origin`'s token.
    static func account(for origin: LuunaOrigin) -> String { origin.description }

    /// The saved origin (the standard origin when none is saved or it cannot be read) and token.
    func load() -> Saved {
        var saved = loadHost()
        do {
            let read = try Self.token(for: saved, keys: keys)
            saved.token = read.token
            if read.unmatched { saved.notice = Self.joined(saved.notice, Self.unmatchedTokenNotice) }
        } catch {
            Log.luuna.error("Luuna token could not be read: \(Log.code(error), privacy: .public)")
            saved.notice = Self.joined(saved.notice, "The Luuna token could not be read from the Keychain.")
        }
        return saved
    }

    /// `saved.origin`'s token. Until the next save moves it, the token kept before tokens were keyed by origin stands
    /// for the origin saved in `luuna-host.json` only; without one it is `unmatched` and lent to no origin. Reads
    /// only, so launch can run it off the main actor.
    static func token(for saved: Saved, keys: AccountKeyStore) throws -> (token: String?, unmatched: Bool) {
        if let token = try keys.account(account(for: saved.origin)).read() { return (token, false) }
        guard let legacy = try keys.read() else { return (nil, false) }
        return saved.originIsSaved ? (legacy, false) : (nil, true)
    }

    /// Local host metadata is quick to read; the Keychain credential is loaded separately on launch.
    func loadHost() -> Saved {
        var notices: [String] = []
        var saved = Saved(origin: .standard)
        do {
            let load = try host.load()
            if let access = load.value {
                saved.origin = access.origin
                saved.originIsSaved = true
            }
            if load.movedAside != nil {
                notices.append("The saved Luuna runtime URL could not be read and was moved aside.")
            }
        } catch {
            Log.luuna.error(
                "Luuna host file could not be read: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            notices.append("The saved Luuna runtime URL could not be read: \(error.localizedDescription)")
        }
        saved.notice = notices.isEmpty ? nil : notices.joined(separator: " ")
        return saved
    }

    /// Saves `origin`'s token (nil keeps the one saved for that origin, empty removes it), and only then makes
    /// `origin` the saved host, so a refused token never leaves `origin` paired with another origin's token.
    /// After host persistence succeeds, clears quarantined legacy credentials, including for nil-token
    /// keep/connect operations (which do not themselves write a per-origin token). Cleanup refusal is a failure:
    /// persistence may already have succeeded, but callers must not reconnect or report completed removal.
    /// Returns the token now in effect.
    func save(origin: LuunaOrigin, token: String?) -> Result<String?, Failure> {
        let effective: String?
        do {
            try moveLegacyToken()
            let tokens = keys.account(Self.account(for: origin))
            if let token {
                let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                try tokens.save(trimmed)
                effective = trimmed.isEmpty ? nil : trimmed
            } else {
                effective = try tokens.read()
            }
        } catch {
            Log.luuna.error("Luuna token could not be stored: \(Log.code(error), privacy: .public)")
            return .failure(
                Failure(message: "The token could not be stored in the Keychain: \(error.localizedDescription)"))
        }
        do {
            try host.save(LuunaHostAccess(origin: origin))
        } catch {
            Log.luuna.error(
                "Luuna origin could not be saved: \(Log.code(error), privacy: .public) \(error.localizedDescription, privacy: .private(mask: .hash))"
            )
            return .failure(Failure(message: "The runtime URL could not be saved: \(error.localizedDescription)"))
        }
        do {
            try keys.account(Self.unmatchedAccount).save("")
        } catch {
            Log.luuna.error("Unmatched Luuna token could not be removed: \(Log.code(error), privacy: .public)")
            return .failure(
                Failure(message: "The unmatched Luuna token could not be removed from the Keychain. Try again."))
        }
        return .success(effective)
    }

    /// Moves the token kept before tokens were keyed by origin out of the service's own account, before the host
    /// can change: to the account of the origin saved in `luuna-host.json` (unless it already holds a newer one),
    /// or, with no saved origin to match, to `unmatchedAccount`, quarantined until a save fully succeeds.
    private func moveLegacyToken() throws {
        guard let legacy = try keys.read() else { return }
        let owner = (try? host.load())?.value?.origin
        let target = keys.account(owner.map(Self.account(for:)) ?? Self.unmatchedAccount)
        if try target.read() == nil { try target.save(legacy) }
        try keys.save("")
    }

    private static func joined(_ notice: String?, _ addition: String) -> String {
        [notice, addition].compactMap { $0 }.joined(separator: " ")
    }
}
