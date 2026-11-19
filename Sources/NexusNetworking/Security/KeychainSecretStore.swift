import Foundation
import NexusCore
import Security

/// ``SecretStore`` backed by Keychain generic passwords (the production backend).
///
/// - Service: `"<servicePrefix>.<kind>"`, by default `com.nexusdm.NexusDownloadManager.credentials`,
///   `….cookies` and `….proxy`.
/// - Account: the download UUID string, or `"proxy"`.
/// - Accessibility: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (never synced or migrated).
/// - Writes are update-or-add.
public struct KeychainSecretStore: SecretStore, Hashable {
    public let servicePrefix: String

    /// - Parameter servicePrefix: tests pass a unique prefix so they never touch real entries.
    public init(servicePrefix: String = AppPaths.bundleIdentifier) {
        self.servicePrefix = servicePrefix
    }

    /// Keychain service name for `kind`.
    public func service(for kind: SecretKind) -> String {
        "\(servicePrefix).\(kind.rawValue)"
    }

    private func baseQuery(kind: SecretKind, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: kind),
            kSecAttrAccount as String: account,
        ]
    }

    public func setSecret(_ data: Data, kind: SecretKind, account: String) throws {
        guard !account.isEmpty else { throw NexusError.keychain("empty account") }
        let query = baseQuery(kind: kind, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = query
            for (k, v) in attributes { add[k] = v }
            add[kSecAttrLabel as String] = "Nexus Download Manager (\(kind.rawValue))"
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Self.error(addStatus, "add") }
        default:
            throw Self.error(status, "update")
        }
    }

    public func secret(kind: SecretKind, account: String) throws -> Data? {
        var query = baseQuery(kind: kind, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw NexusError.keychain("unexpected item type") }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw Self.error(status, "read")
        }
    }

    public func deleteSecret(kind: SecretKind, account: String) throws {
        let status = SecItemDelete(baseQuery(kind: kind, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status, "delete") }
    }

    static func error(_ status: OSStatus, _ operation: String) -> NexusError {
        let message = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
        return NexusError.keychain("\(operation) failed: \(message) (\(status))")
    }
}
