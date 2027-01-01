import Foundation
import Security

public enum URLTriggerSecretStoreError: LocalizedError, Equatable {
    case keychainError(OSStatus)
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return message
            }
            return "Keychain error (OSStatus \(status))"
        case .invalidData:
            return "Stored URL trigger secret could not be decoded as UTF-8."
        }
    }
}

public protocol URLTriggerSecretStore {
    func loadSecret() throws -> String?
    func saveSecret(_ secret: String) throws
    func deleteSecret() throws
}

public struct KeychainURLTriggerSecretStore: URLTriggerSecretStore, Sendable {
    public static let defaultService = "app.keyloo.Keyloo"
    public static let defaultAccount = "urlTriggerSecret"

    public let service: String
    public let account: String

    public init(
        service: String = KeychainURLTriggerSecretStore.defaultService,
        account: String = KeychainURLTriggerSecretStore.defaultAccount
    ) {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func loadSecret() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw URLTriggerSecretStoreError.keychainError(status)
        }
        guard let data = item as? Data,
            let secret = String(data: data, encoding: .utf8)
        else {
            throw URLTriggerSecretStoreError.invalidData
        }
        return secret
    }

    public func saveSecret(_ secret: String) throws {
        let data = Data(secret.utf8)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw URLTriggerSecretStoreError.keychainError(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw URLTriggerSecretStoreError.keychainError(addStatus)
        }
    }

    public func deleteSecret() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw URLTriggerSecretStoreError.keychainError(status)
        }
    }
}
