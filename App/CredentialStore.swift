import Foundation
import Security

/// Stores pairing credentials per Apple TV in the Keychain.
enum CredentialStore {
    private static let service = "com.siliwafer.MenuMote.pairing"

    /// Matches one Apple TV's keys, or everyone's without `deviceID`.
    private static func query(_ deviceID: String? = nil) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let deviceID { q[kSecAttrAccount as String] = deviceID }
        return q
    }

    static func load(_ deviceID: String) -> PairingCredentials? {
        var q = query(deviceID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(PairingCredentials.self, from: data)
    }

    /// Whether any Apple TV has been paired, even one that isn't on the network right now.
    static var hasAny: Bool {
        var q = query()
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    static func save(_ creds: PairingCredentials, for deviceID: String) -> OSStatus {
        guard let data = try? JSONEncoder().encode(creds) else { return errSecParam }
        delete(deviceID)
        var q = query(deviceID)
        q[kSecValueData as String] = data
        q[kSecAttrLabel as String] = "MenuMote Apple TV pairing"
        return SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ deviceID: String) {
        SecItemDelete(query(deviceID) as CFDictionary)
    }
}
