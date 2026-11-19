import Foundation
import NexusCore
import os

/// Category of secret; each kind maps to its own Keychain service
/// (`com.nexusdm.NexusDownloadManager.<kind>`).
public enum SecretKind: String, Sendable, Hashable, CaseIterable {
    /// HTTP/FTP credentials of a download (account = download UUID).
    case credentials
    /// Raw `Cookie` header of a download (account = download UUID).
    case cookies
    /// Proxy password (account = ``SecretAccount/proxy``).
    case proxy
}

/// Storage for secrets (credentials, cookies, proxy password). Secrets are never written to
/// SQLite, logs or files; the production backend is ``KeychainSecretStore``.
///
/// Implementations are synchronous and thread-safe. Keychain calls are fast but may block
/// briefly; call them from a background task, not the main thread.
public protocol SecretStore: Sendable {
    /// Creates or replaces a secret.
    func setSecret(_ data: Data, kind: SecretKind, account: String) throws
    /// Returns the secret, or nil when none is stored.
    func secret(kind: SecretKind, account: String) throws -> Data?
    /// Deletes a secret (no error when it does not exist).
    func deleteSecret(kind: SecretKind, account: String) throws
}

/// Account naming for ``SecretStore`` entries.
public enum SecretAccount {
    /// Account used for the proxy password.
    public static let proxy = "proxy"

    /// Account used for a download's credentials/cookies (its UUID string).
    public static func download(_ id: UUID) -> String { id.uuidString }
}

/// In-memory ``SecretStore``. **Not persistent**: intended for tests, SwiftUI previews and
/// environments where the Keychain is unavailable. Contents disappear with the process.
public final class InMemorySecretStore: SecretStore {
    private struct Key: Hashable { let kind: SecretKind; let account: String }
    private let storage = OSAllocatedUnfairLock<[Key: Data]>(initialState: [:])

    public init() {}

    public func setSecret(_ data: Data, kind: SecretKind, account: String) throws {
        guard !account.isEmpty else { throw NexusError.keychain("empty account") }
        storage.withLock { $0[Key(kind: kind, account: account)] = data }
    }

    public func secret(kind: SecretKind, account: String) throws -> Data? {
        storage.withLock { $0[Key(kind: kind, account: account)] }
    }

    public func deleteSecret(kind: SecretKind, account: String) throws {
        _ = storage.withLock { $0.removeValue(forKey: Key(kind: kind, account: account)) }
    }

    /// Number of stored secrets (diagnostics/tests).
    public var count: Int { storage.withLock { $0.count } }
}
