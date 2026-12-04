import Foundation
import Security

public final class KeychainService: Sendable {
    private static let service = "com.zjuconnect.mac"
    private static let account = "network_password"
    private static let fallbackDefaultsKey = "ZJUConnectMac.FallbackCredential"

    public init() {}

    public func savePassword(_ password: String) {
        let data = Data(password.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]

        SecItemDelete(query as CFDictionary)

        if password.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.fallbackDefaultsKey)
            return
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: Self.fallbackDefaultsKey)
        } else {
            // Fallback when running in environments without Keychain access
            UserDefaults.standard.set(data.base64EncodedString(), forKey: Self.fallbackDefaultsKey)
        }
    }

    public func loadPassword() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8) {
            return str
        }

        if let b64 = UserDefaults.standard.string(forKey: Self.fallbackDefaultsKey),
           let data = Data(base64Encoded: b64),
           let str = String(data: data, encoding: .utf8) {
            return str
        }

        return ""
    }
}
