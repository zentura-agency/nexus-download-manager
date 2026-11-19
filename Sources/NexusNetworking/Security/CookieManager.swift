import Foundation
import NexusCore

/// Stores per-download `Cookie` header values in a ``SecretStore`` (Keychain in production).
/// Cookies are never persisted anywhere else; ``NexusCore/DownloadItem/hasCookies`` records only
/// their presence.
public struct CookieManager: Sendable {
    public let store: any SecretStore

    public init(store: any SecretStore) {
        self.store = store
    }

    /// Saves (or, for nil/empty, deletes) the cookies of a download.
    public func setCookies(_ cookieHeader: String?, for downloadID: UUID) throws {
        let account = SecretAccount.download(downloadID)
        guard let value = cookieHeader?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            try store.deleteSecret(kind: .cookies, account: account)
            return
        }
        guard HTTPHeaderManager.isSafe(name: "Cookie", value: value) else {
            throw NexusError.invalidArgument("cookie header contains forbidden characters")
        }
        try store.setSecret(Data(value.utf8), kind: .cookies, account: account)
    }

    /// The stored `Cookie` header value, if any.
    public func cookies(for downloadID: UUID) throws -> String? {
        guard let data = try store.secret(kind: .cookies, account: SecretAccount.download(downloadID)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func removeCookies(for downloadID: UUID) throws {
        try store.deleteSecret(kind: .cookies, account: SecretAccount.download(downloadID))
    }

    /// Joins cookies (e.g. from a browser extension's cookie list) into one header value.
    public static func headerValue(from pairs: [(name: String, value: String)]) -> String {
        pairs.filter { !$0.name.isEmpty }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}
