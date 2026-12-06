import DailyCore
import Foundation
import Security

/// The Luuna engine's two secrets, both in the Luuna Keychain service (`app.dailyworkspace.luuna`) under their own
/// accounts, never in a file and never logged:
/// - the per-app token the user mints with `lu agent token daily-workspace --json` and pastes in Settings, which
///   picks the `daily-workspace` profile on Luuna's agent socket;
/// - the 32-byte seal key, generated here once, that Luuna uses (in memory, per connection) to AES-GCM seal this
///   app's transcripts in its journal. Only this app holds it.
struct LuunaAgentCredentials: Sendable {
    /// Neither account name is a runtime origin, so they never collide with the per-origin runtime tokens.
    static let tokenAccount = "agent-token"
    /// The Sentinel's own token (`lu agent token daily-workspace-sentinel --json`), for its read-only profile.
    static let sentinelTokenAccount = "sentinel-token"
    static let sealKeyAccount = "agent-seal-key"
    static let sealKeyBytes = 32

    let keys: AccountKeyStore
    /// Fills a new seal key; tests replace it.
    var randomBytes: @Sendable (Int) -> Data? = { LuunaAgentCredentials.secureRandomBytes($0) }
    /// Which token this engine sends: the Assistant's, or the Sentinel's.
    var account = LuunaAgentCredentials.tokenAccount

    enum Failure: Error, Equatable {
        /// Not the 64 hex characters `lu agent token` prints.
        case malformedToken
        /// The saved seal key is not 32 bytes of base64; it is left as it is.
        case malformedSealKey
        case randomUnavailable
    }

    /// The saved agent token, or nil when none is saved.
    func token() throws -> String? {
        let token = try keys.account(account).read()?.trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }

    /// Save a pasted token (surrounding whitespace dropped); an empty one removes it.
    func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || Self.isWellFormedToken(trimmed) else { throw Failure.malformedToken }
        try keys.account(account).save(trimmed)
    }

    /// 64 hex digits; the UTF-8 count rules out non-ASCII digits.
    static func isWellFormedToken(_ token: String) -> Bool {
        token.utf8.count == 64 && token.allSatisfy(\.isHexDigit)
    }

    /// The seal key, generated and saved the first time. A Keychain read error is thrown, never answered with a new
    /// key: a new key would make Luuna refuse every conversation sealed with the old one (`seal_key_mismatch`).
    func sealKey() throws -> Data {
        let account = keys.account(Self.sealKeyAccount)
        if let saved = try account.read() {
            guard let key = Data(base64Encoded: saved), key.count == Self.sealKeyBytes else {
                throw Failure.malformedSealKey
            }
            return key
        }
        guard let key = randomBytes(Self.sealKeyBytes), key.count == Self.sealKeyBytes else {
            throw Failure.randomUnavailable
        }
        try account.save(key.base64EncodedString())
        return key
    }

    static func secureRandomBytes(_ count: Int) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
        return Data(bytes)
    }
}
