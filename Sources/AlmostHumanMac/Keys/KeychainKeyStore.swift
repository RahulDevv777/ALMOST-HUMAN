import Foundation
import AlmostHumanCore
import os
import Security

public struct KeychainError: LocalizedError {
    public let errorDescription: String?
}

/// API keys in the Mac's Keychain, one item per provider. Never written anywhere else.
public struct KeychainKeyStore: KeyStore {
    private let service: String

    public init(service: String = "ai.almosthuman.keys") { self.service = service }

    private func query(_ provider: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: provider]
    }

    public func key(for providerID: String) -> String? {
        var q = query(providerID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data else {
            // A saved key that can't be read leaves its reason in the Mac's log: the number only, never the key (BUG-31).
            if status != errSecItemNotFound {
                Logger(subsystem: "ai.almosthuman.app", category: "keys").error("Keychain read for \(providerID, privacy: .public) failed: \(status, privacy: .public)")
            }
            return nil
        }
        let s = String(decoding: data, as: UTF8.self)
        return s.isEmpty ? nil : s
    }

    public func save(_ key: String, for providerID: String) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let status = SecItemUpdate(query(providerID) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(providerID)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let s = SecItemAdd(add as CFDictionary, nil)
            if s != errSecSuccess { throw KeychainError(errorDescription: "Couldn't save the key in the Keychain (\(s)).") }
        } else if status != errSecSuccess {
            throw KeychainError(errorDescription: "Couldn't save the key in the Keychain (\(status)).")
        }
    }

    public func delete(for providerID: String) throws {
        let s = SecItemDelete(query(providerID) as CFDictionary)
        if s != errSecSuccess && s != errSecItemNotFound { throw KeychainError(errorDescription: "Couldn't remove the key (\(s)).") }
    }

    /// What the UI shows for a saved key: only its last four characters.
    public static func lastFour(_ key: String) -> String {
        key.count > 4 ? "••••" + key.suffix(4) : "••••"
    }
}
