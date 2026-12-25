import Foundation
import Security

/// Keeps the sign-in token. It stays on this phone: it is not in backups and
/// does not move to a new one.
struct Keychain {
    let service: String
    private static let account = "session"

    init(service: String) {
        self.service = service
        // The Keychain outlives a deleted app. Someone who installs it again
        // should not find themselves signed in.
        let key = "keychainReady." + service
        if !UserDefaults.standard.bool(forKey: key) {
            delete()
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: Self.account]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(_ token: String) -> Bool {
        delete()
        var q = query
        q[kSecValueData] = Data(token.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
