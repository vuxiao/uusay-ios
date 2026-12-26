import Foundation
import Security

public enum KeychainStore {
    private static let service = "com.uusay.agent.tokens"

    public static func saveToken(_ token: String, forNodeId id: String) {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    public static func loadToken(forNodeId id: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func deleteToken(forNodeId id: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
        SecItemDelete(query as CFDictionary)
    }

    public static func saveProfiles(_ profiles: [ServerNodeProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        UserDefaults.standard.set(data, forKey: "uusay.server.profiles")
    }

    public static func loadProfiles() -> [ServerNodeProfile] {
        guard let data = UserDefaults.standard.data(forKey: "uusay.server.profiles"),
              let list = try? JSONDecoder().decode([ServerNodeProfile].self, from: data) else {
            return []
        }
        return list
    }

    public static func saveActiveNodeId(_ id: String?) {
        UserDefaults.standard.set(id, forKey: "uusay.server.active_id")
    }

    public static func loadActiveNodeId() -> String? {
        UserDefaults.standard.string(forKey: "uusay.server.active_id")
    }
}
