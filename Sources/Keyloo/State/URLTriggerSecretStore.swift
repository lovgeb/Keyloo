import Foundation
import KeylooCore
import Security

private final class SecretOperationCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled: Bool = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}

internal enum URLTriggerSecretOutcome<Value: Sendable>: Sendable {
    case success(Value)
    case superseded
    case failure(Error)
}

/// Serializes all `URLTriggerSecretStore` reads and writes onto a single FIFO background queue
/// and enforces monotonic generation + cancellation checks immediately before every Keychain I/O call.
internal final class URLTriggerSecretCoordinator: @unchecked Sendable {
    private let secretStore: any URLTriggerSecretStore
    private let queue = DispatchQueue(
        label: "com.keyloo.url-trigger-secret-store",
        qos: .userInitiated
    )
    private let lock = NSLock()
    private var generation: UInt64 = 0

    init(secretStore: any URLTriggerSecretStore) {
        self.secretStore = secretStore
    }

    var currentGeneration: UInt64 {
        lock.withLock { generation }
    }

    @discardableResult
    func advanceGeneration() -> UInt64 {
        lock.withLock {
            generation &+= 1
            return generation
        }
    }

    func loadSecret(expectedGeneration: UInt64) async -> URLTriggerSecretOutcome<String?> {
        await enqueue(expectedGeneration: expectedGeneration) { store, isValid in
            guard isValid() else { return .superseded }
            let stored = try store.loadSecret()
            guard isValid() else { return .superseded }
            return .success(stored)
        }
    }

    func ensureSecret(expectedGeneration: UInt64) async -> URLTriggerSecretOutcome<String> {
        await enqueue(expectedGeneration: expectedGeneration) { store, isValid in
            guard isValid() else { return .superseded }
            if let existing = try store.loadSecret(), !existing.isEmpty {
                guard isValid() else { return .superseded }
                return .success(existing)
            }
            let generated = MacroURLParser.generateSecretToken()
            guard isValid() else { return .superseded }
            try store.saveSecret(generated)
            guard isValid() else { return .superseded }
            return .success(generated)
        }
    }

    func migrateLegacySecret(
        _ trimmedSecret: String,
        expectedGeneration: UInt64
    ) async -> URLTriggerSecretOutcome<String> {
        await enqueue(expectedGeneration: expectedGeneration) { store, isValid in
            guard isValid() else { return .superseded }
            if let existing = try store.loadSecret(), !existing.isEmpty {
                guard isValid() else { return .superseded }
                return .success(existing)
            }
            guard isValid() else { return .superseded }
            try store.saveSecret(trimmedSecret)
            guard isValid() else { return .superseded }
            return .success(trimmedSecret)
        }
    }

    func saveRegeneratedSecret(
        _ newSecret: String,
        expectedGeneration: UInt64
    ) async -> URLTriggerSecretOutcome<String> {
        await enqueue(expectedGeneration: expectedGeneration) { store, isValid in
            guard isValid() else { return .superseded }
            try store.saveSecret(newSecret)
            guard isValid() else { return .superseded }
            return .success(newSecret)
        }
    }

    private func isStillValid(
        expectedGeneration: UInt64,
        cancellationFlag: SecretOperationCancellationFlag
    ) -> Bool {
        if cancellationFlag.isCancelled {
            return false
        }
        return lock.withLock { generation == expectedGeneration }
    }

    private func enqueue<Value: Sendable>(
        expectedGeneration: UInt64,
        operation: @escaping @Sendable (
            any URLTriggerSecretStore,
            @Sendable () -> Bool
        ) throws -> URLTriggerSecretOutcome<Value>
    ) async -> URLTriggerSecretOutcome<Value> {
        let cancellationFlag = SecretOperationCancellationFlag()
        if Task.isCancelled {
            return .superseded
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [weak self] in
                    guard let self else {
                        continuation.resume(returning: .superseded)
                        return
                    }
                    let checkValid: @Sendable () -> Bool = { [weak self] in
                        guard let self else { return false }
                        return self.isStillValid(
                            expectedGeneration: expectedGeneration,
                            cancellationFlag: cancellationFlag
                        )
                    }
                    guard checkValid() else {
                        continuation.resume(returning: .superseded)
                        return
                    }
                    do {
                        let outcome = try operation(self.secretStore, checkValid)
                        guard checkValid() else {
                            continuation.resume(returning: .superseded)
                            return
                        }
                        continuation.resume(returning: outcome)
                    } catch {
                        guard checkValid() else {
                            continuation.resume(returning: .superseded)
                            return
                        }
                        continuation.resume(returning: .failure(error))
                    }
                }
            }
        } onCancel: {
            cancellationFlag.cancel()
        }
    }
}

public enum URLTriggerSecretStoreError: LocalizedError, Equatable {
    case keychainError(OSStatus)
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            return Self.plainLanguageMessage(for: status)
        case .invalidData:
            return
                "The stored URL trigger token in Keychain could not be read. "
                + "Regenerate the URL trigger token or try again."
        }
    }

    public static func userFacingMessage(for error: Error) -> String {
        if let storeError = error as? URLTriggerSecretStoreError,
            let description = storeError.errorDescription
        {
            return description
        }
        return
            "Keyloo could not access the URL trigger token in Keychain. "
            + "Unlock your login Keychain or allow access in Keychain Access, then try again."
    }

    private static func plainLanguageMessage(for status: OSStatus) -> String {
        switch status {
        case errSecAuthFailed:
            return
                "Keychain access was denied or your Keychain is locked. "
                + "Unlock your login Keychain in Keychain Access and try again."
        case errSecInteractionNotAllowed:
            return "macOS Keychain is locked or unavailable right now. Unlock your login Keychain and try again."
        case errSecUserCanceled:
            return "Keychain access was cancelled. Allow Keyloo to access Keychain when prompted, then try again."
        case errSecNoSuchKeychain:
            return "Your login Keychain could not be found. Check Keychain Access and try again."
        case errSecReadOnly:
            return "Your login Keychain is read-only and could not save the URL trigger token."
        case errSecDuplicateItem:
            return
                "Keyloo found a conflicting URL trigger token entry in Keychain. "
                + "Check Keychain Access and try again."
        case errSecMissingEntitlement:
            return
                "Keyloo does not have permission to access Keychain in this build. "
                + "Check your Keychain settings and try again."
        default:
            return
                "Keyloo could not access the URL trigger token in Keychain. "
                + "Unlock your login Keychain or allow access in Keychain Access, then try again."
        }
    }
}

public protocol URLTriggerSecretStore: Sendable {
    func loadSecret() throws -> String?
    func saveSecret(_ secret: String) throws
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
}
