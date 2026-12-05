import Foundation
import Security

public final class KeychainService: Sendable {
    private static let service = "com.zjuconnect.mac"
    private static let account = "network_password"
    private static let fallbackDefaultsKey = "ZJUConnectMac.FallbackCredential"

    public init() {}

    @discardableResult
    public func savePassword(_ password: String) -> Bool {
        let data = Data(password.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]

        // Always purge any legacy plaintext/Base64 fallback from UserDefaults
        UserDefaults.standard.removeObject(forKey: Self.fallbackDefaultsKey)

        if password.isEmpty {
            SecItemDelete(query as CFDictionary)
            return true
        }

        // Prefer in-place SecItemUpdate first to preserve existing Keychain ACLs across builds
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }

        if updateStatus != errSecItemNotFound {
            SecItemDelete(query as CFDictionary)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        return addStatus == errSecSuccess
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
            UserDefaults.standard.removeObject(forKey: Self.fallbackDefaultsKey)
            return str
        }

        // One-time migration if a legacy fallback entry exists: migrate into Keychain and delete from UserDefaults
        if let b64 = UserDefaults.standard.string(forKey: Self.fallbackDefaultsKey),
           let data = Data(base64Encoded: b64),
           let str = String(data: data, encoding: .utf8) {
            _ = savePassword(str)
            return str
        }

        return ""
    }
}
