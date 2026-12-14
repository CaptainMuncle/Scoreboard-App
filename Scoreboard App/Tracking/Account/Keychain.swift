import Foundation
import Security

/// Tiny Keychain wrapper for the sign-in token.
nonisolated enum Keychain {
    private static let service = "com.scoped.tracking"
    /// Shared with the "SCOPED" share extension, so it can send links while you're signed in.
    /// (Team ID prefix + the group in both targets' entitlements.)
    static let sharedGroup = "W4XN8BWS8G.com.scoped.myapp.shared"

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        var shared = add
        shared[kSecAttrAccessGroup as String] = sharedGroup
        // if the shared group isn't available (unsigned builds), keep it for this app only
        if SecItemAdd(shared as CFDictionary, nil) != errSecSuccess {
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
