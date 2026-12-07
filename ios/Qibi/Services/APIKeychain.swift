import Foundation
import Security

/// Synchronous operations are isolated with AccessStore; tests substitute memory only.
@MainActor
protocol APIKeySecureStore {
    func readKey() throws -> String?
    func saveKey(_ key: String) throws
    func deleteKey() throws
}

enum APIKeychainError: Error, LocalizedError {
    case status(OSStatus)
    case invalidStoredData

    /// Only fixed copy and a numeric OSStatus are exposed; never Security/NSError descriptions.
    var safeMessage: String {
        switch self {
        case .status(errSecMissingEntitlement):
            return "签名缺少钥匙串访问权限（-34018），请检查签名工具与描述文件并重新签名。"
        case .status(errSecInteractionNotAllowed), .status(errSecNotAvailable):
            return "钥匙串暂不可用，请解锁设备后重试。"
        case .status(let status):
            return "钥匙串操作未成功（错误 \(status)），请稍后重试。"
        case .invalidStoredData:
            return "已保存的密钥数据无法读取，请重新保存或删除。"
        }
    }

    var errorDescription: String? { safeMessage }
}

@MainActor
struct APIKeychain: APIKeySecureStore {
    // Stable across app versions. No shared access group or extra entitlement.
    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.louisvuittonty.qibi.wallhaven",
         kSecAttrAccount as String: "api-key",
         kSecAttrSynchronizable as String: false]
    }

    func readKey() throws -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw APIKeychainError.status(status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw APIKeychainError.invalidStoredData
        }
        return key
    }

    func saveKey(_ key: String) throws {
        let normalized = try APIKeyFormat.normalize(key)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(normalized.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        // Never delete before replacing: a failed write must preserve the old key.
        var status = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = identity.merging(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                // Another writer inserted after our lookup; one atomic update suffices.
                status = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw APIKeychainError.status(status) }
    }

    func deleteKey() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw APIKeychainError.status(status)
        }
    }
}
