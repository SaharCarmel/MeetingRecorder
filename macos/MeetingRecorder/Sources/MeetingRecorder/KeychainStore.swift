import Foundation
import Security

/// Persists small secrets (API keys) in the macOS Keychain as generic passwords
/// under the service identifier `com.saharcarmel.meetingrecorder`.
enum KeychainStore {
    /// Keychain service name shared by all items stored by this app.
    private static let service = "com.saharcarmel.meetingrecorder"

    /// Base query dictionary identifying a single generic-password item by account.
    private static func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    /// Returns the stored string value for `key`, or `nil` if absent/unreadable.
    static func get(_ key: String) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    /// Stores (or replaces) the string `value` for `key`.
    ///
    /// An empty value deletes the item so that "no key" is represented consistently.
    static func set(_ key: String, _ value: String) {
        guard !value.isEmpty else {
            delete(key)
            return
        }

        guard let data = value.data(using: .utf8) else { return }

        let query = baseQuery(key)
        let attributes: [String: Any] = [kSecValueData as String: data]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    /// Removes any stored item for `key`. No-op if none exists.
    static func delete(_ key: String) {
        SecItemDelete(baseQuery(key) as CFDictionary)
    }
}
