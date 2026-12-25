import Foundation
import Security

/// Abstraction for persisting sensitive imported profile configurations
/// (WireGuard private keys, VLESS UUIDs, Hysteria 2 secrets, OpenVPN creds)
/// outside plaintext `UserDefaults`.
protocol ProfileSecretStore: Sendable {
    func saveSecret(_ secret: String, for id: String)
    func loadSecret(for id: String) -> String?
    func deleteSecret(for id: String)
}

/// Hardware-backed Apple Keychain store scoped strictly to this device
/// (never synced to iCloud Keychain or plaintext backups).
final class KeychainProfileSecretStore: ProfileSecretStore, @unchecked Sendable {
    private let service: String

    init(service: String = "app.onevpn.profiles") {
        self.service = service
    }

    func saveSecret(_ secret: String, for id: String) {
        let data = Data(secret.utf8)
        let query = baseQuery(for: id)
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecAttrSynchronizable as String] = kCFBooleanFalse
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func loadSecret(for id: String) -> String? {
        var query = baseQuery(for: id)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func deleteSecret(for id: String) {
        SecItemDelete(baseQuery(for: id) as CFDictionary)
    }

    private func baseQuery(for id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id
        ]
    }
}

/// Thread-safe in-memory secret store used for deterministic unit tests.
final class InMemoryProfileSecretStore: ProfileSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func saveSecret(_ secret: String, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        storage[id] = secret
    }

    func loadSecret(for id: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    func deleteSecret(for id: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: id)
    }
}
