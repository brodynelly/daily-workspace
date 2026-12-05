import Foundation
import LocalAuthentication
import Security

/// Storage for an Assistant API key or Luuna runtime token.
protocol APIKeyStore: Sendable {
    func read() throws -> String?
    /// Store `key`; an empty key deletes it.
    func save(_ key: String) throws
}

/// A Keychain service that keeps one credential per account: the Luuna token per runtime origin. Its own `read` and
/// `save` use its default account.
protocol AccountKeyStore: APIKeyStore {
    /// The credential kept under `name` in the same service.
    func account(_ name: String) -> APIKeyStore
}

/// Credentials live only in the login Keychain, never in app settings or the vault.
struct KeychainAPIKeyStore: AccountKeyStore {
    var service: String
    var account = "api-key"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func account(_ name: String) -> APIKeyStore {
        KeychainAPIKeyStore(service: service, account: name)
    }

    func read() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        // Startup and background reads must not wait on a Keychain authorization sheet.
        // Explicit saves may prompt; an unreadable credential stays unavailable.
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            // The service and account name the item; neither is secret. errSecInteractionNotAllowed (-25308)
            // means the item's access list does not include this build of the app.
            Log.app.error(
                "Keychain read failed: \(service, privacy: .public) / \(account, privacy: .public), OSStatus \(status, privacy: .public)"
            )
            throw keychainError(status)
        }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String) throws {
        if key.isEmpty {
            let status = SecItemDelete(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
            return
        }
        let update = SecItemUpdate(
            baseQuery as CFDictionary, [kSecValueData as String: Data(key.utf8)] as CFDictionary)
        if update == errSecItemNotFound {
            var entry = baseQuery
            entry[kSecValueData as String] = Data(key.utf8)
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let status = SecItemAdd(entry as CFDictionary, nil)
            guard status == errSecSuccess else { throw keychainError(status) }
        } else if update != errSecSuccess {
            throw keychainError(update)
        }
    }

    private func keychainError(_ status: OSStatus) -> NSError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain access failed."
        return NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: text])
    }
}
