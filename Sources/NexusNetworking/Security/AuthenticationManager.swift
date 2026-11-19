import Foundation
import NexusCore

/// Stores download credentials and the proxy password in a ``SecretStore``.
/// ``NexusCore/DownloadItem/hasCredentials`` records only their presence; the values never leave
/// the store except to build a request.
public struct AuthenticationManager: Sendable {
    public let store: any SecretStore

    public init(store: any SecretStore) {
        self.store = store
    }

    // MARK: Download credentials

    public func setCredentials(_ credentials: HTTPCredentials, for downloadID: UUID) throws {
        let data = try JSONEncoder().encode(credentials)
        try store.setSecret(data, kind: .credentials, account: SecretAccount.download(downloadID))
    }

    public func credentials(for downloadID: UUID) throws -> HTTPCredentials? {
        guard let data = try store.secret(kind: .credentials, account: SecretAccount.download(downloadID)) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(HTTPCredentials.self, from: data)
        } catch {
            throw NexusError.keychain("stored credentials are unreadable")
        }
    }

    public func removeCredentials(for downloadID: UUID) throws {
        try store.deleteSecret(kind: .credentials, account: SecretAccount.download(downloadID))
    }

    /// Stores credentials from a request (`username`/`password`) or from URL user-info.
    /// Returns true when credentials were stored.
    @discardableResult
    public func storeCredentials(username: String?, password: String?, for downloadID: UUID) throws -> Bool {
        guard let user = username, !user.isEmpty else { return false }
        try setCredentials(HTTPCredentials(user: user, password: password ?? ""), for: downloadID)
        return true
    }

    // MARK: Proxy

    public func setProxyPassword(_ password: String?) throws {
        guard let p = password, !p.isEmpty else {
            try store.deleteSecret(kind: .proxy, account: SecretAccount.proxy)
            return
        }
        try store.setSecret(Data(p.utf8), kind: .proxy, account: SecretAccount.proxy)
    }

    public func proxyPassword() throws -> String? {
        guard let data = try store.secret(kind: .proxy, account: SecretAccount.proxy) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Removes every secret belonging to a download (credentials and cookies).
    public func removeAllSecrets(for downloadID: UUID) throws {
        try store.deleteSecret(kind: .credentials, account: SecretAccount.download(downloadID))
        try store.deleteSecret(kind: .cookies, account: SecretAccount.download(downloadID))
    }
}
