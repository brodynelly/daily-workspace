import Combine
import DailyCore
import Foundation

// The Sentinel's wiring (docs/SENTINEL.md): adapters build its snapshot, a read-only sibling of the Assistant judges
// what detectors find, and the digest goes out as one notification. Its limits are Settings → AI → Sentinel.
extension AppModel {
    func observeSentinel(start: Bool) {
        sentinelEngine.runtimeConnection = { [weak self] in
            guard let self, let token = self.luunaWorkToken, !token.isEmpty else { return nil }
            return LuunaConnection(origin: self.luuna.origin, token: token)
        }
        sentinel.makeSession = { [weak self] remaining in self?.makeSentinelSession(remainingTokens: remaining) }
        sentinel.makeSnapshot = { [weak self] in
            guard let self else { return SentinelSnapshot(now: Date()) }
            return await self.makeSentinelSnapshot()
        }
        sentinel.deliver = { findings in SentinelNotifier.post(findings) }
        sentinel.vaultKey = { [weak self] in self?.vaultSession.vault?.root.standardizedFileURL.path }
        preferences.$assistantEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] enabled in if !enabled { self?.sentinel.cancelRunning() } }
            .store(in: &assistantSubscriptions)
        preferences.$sentinel
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] settings in if !settings.enabled { self?.sentinel.cancelRunning() } }
            .store(in: &assistantSubscriptions)
        guard start else { return }
        sentinel.start()
        startSentinelTriggers()
    }

    /// Watch the vault, the Luuna work store and the calendar; restart when the vault changes.
    func startSentinelTriggers() {
        let triggers = SentinelTriggers(
            vaultRoot: { [weak self] in self?.vaultSession.vault?.root },
            luunaChanges: SentinelTriggers.luunaChanges(of: luunaWork))
        triggers.onTrigger = { [weak self] reason in
            // A note changed outside the app: drop the cached note index so the next step reads it fresh.
            if reason == .vaultChanged { self?.assistantContext.invalidateNotes() }
            self?.sentinel.requestSweep(reason: reason)
        }
        triggers.start()
        sentinelTriggers = triggers
        vaultSession.$state
            .dropFirst()
            .map { state -> URL? in
                if case .available(let url) = state { return url.standardizedFileURL }
                return nil
            }
            .removeDuplicates()
            .sink { [weak self] _ in
                // A step that began on the old vault must not mix in the new one.
                self?.sentinel.cancelRunning()
                self?.sentinelTriggers?.stop()
                self?.sentinelTriggers?.start()
                self?.sentinel.requestSweep(reason: .vaultChanged)
            }
            .store(in: &assistantSubscriptions)
    }

    /// A read-only Assistant session for one Sentinel step: the read tools only, no workspace (so no writes or
    /// memory), at most 6 rounds and 8,000 output tokens, fewer when little of the daily token cap is left, nothing
    /// saved to chats. It runs on Luuna's `daily-workspace-sentinel` profile when the Sentinel's own token is saved,
    /// else on the local loop.
    func makeSentinelSession(remainingTokens: Int) -> AssistantSession? {
        guard preferences.assistantEnabled, preferences.sentinel.enabled else { return nil }
        let hasToken = (try? sentinelEngine.credentials.token()) != nil
        let session = assistant.makeSibling(origin: "sentinel", luunaEngine: hasToken ? sentinelEngine : nil)
        session.onSave = nil
        session.setWorkspace(nil)
        // Background checks use the cheap OpenRouter model whenever its key is saved, whatever the Assistant chats on.
        if (try? session.openRouterKeyStore.read())??.isEmpty == false {
            session.setProvider(.openRouter, model: preferences.openRouterModel)
        }
        var limits = AgentRuntimeLimits(preferences.assistantRuntime)
        limits.enabledTools.formIntersection(AssistantTool.readOnly)
        limits.capabilities = .readOnly
        let rounds = max(remainingTokens / SentinelScheduler.roundReserve, 1)
        limits.maxToolRounds = min(limits.maxToolRounds, 6, rounds)
        limits.maxOutputTokens = min(limits.maxOutputTokens, 8_000, remainingTokens / 2)
        limits.engine = hasToken ? .luuna : .local
        session.applyRuntime(limits)
        return session
    }
}
