import Foundation
import NexusCore
import Testing
@testable import NexusNetworking

@Suite("Secret storage", .serialized)
struct SecretStoreTests {
    /// Exercises any backend: set, update, read, delete, kinds are isolated.
    static func roundTrip(_ store: any SecretStore) throws {
        let account = UUID().uuidString
        #expect(try store.secret(kind: .cookies, account: account) == nil)
        try store.setSecret(Data("a=1".utf8), kind: .cookies, account: account)
        try store.setSecret(Data("a=2".utf8), kind: .cookies, account: account) // update path
        #expect(try store.secret(kind: .cookies, account: account) == Data("a=2".utf8))
        #expect(try store.secret(kind: .credentials, account: account) == nil)
        try store.deleteSecret(kind: .cookies, account: account)
        #expect(try store.secret(kind: .cookies, account: account) == nil)
        try store.deleteSecret(kind: .cookies, account: account) // deleting twice is fine
    }

    @Test("Keychain round trip with a unique test service")
    func keychain() throws {
        let store = KeychainSecretStore(servicePrefix: "com.nexusdm.tests.\(UUID().uuidString)")
        #expect(store.service(for: .proxy).hasSuffix(".proxy"))
        let probeAccount = "probe-\(UUID().uuidString)"
        do {
            try store.setSecret(Data([1]), kind: .proxy, account: probeAccount)
        } catch NexusError.keychain(let message) {
            // Headless environments may deny Keychain access; InMemorySecretStore is covered below.
            withKnownIssue("Keychain not accessible in this environment: \(message)") { throw NexusError.keychain(message) }
            return
        }
        defer {
            try? store.deleteSecret(kind: .proxy, account: probeAccount)
        }
        try Self.roundTrip(store)
        let auth = AuthenticationManager(store: store)
        let id = UUID()
        try auth.setCredentials(HTTPCredentials(user: "u", password: "p@ss"), for: id)
        #expect(try auth.credentials(for: id) == HTTPCredentials(user: "u", password: "p@ss"))
        try auth.removeAllSecrets(for: id)
        #expect(try auth.credentials(for: id) == nil)
    }

    @Test("In-memory backend")
    func inMemory() throws {
        let store = InMemorySecretStore()
        try Self.roundTrip(store)
        #expect(store.count == 0)
        #expect(throws: NexusError.self) { try store.setSecret(Data(), kind: .proxy, account: "") }
    }

    @Test("Cookie and authentication managers")
    func managers() throws {
        let store = InMemorySecretStore()
        let cookies = CookieManager(store: store)
        let auth = AuthenticationManager(store: store)
        let id = UUID()

        try cookies.setCookies("sid=1; theme=dark", for: id)
        #expect(try cookies.cookies(for: id) == "sid=1; theme=dark")
        #expect(throws: NexusError.self) { try cookies.setCookies("a=1\r\nX: y", for: id) }
        try cookies.setCookies(nil, for: id)
        #expect(try cookies.cookies(for: id) == nil)
        #expect(CookieManager.headerValue(from: [("a", "1"), ("", "x"), ("b", "2")]) == "a=1; b=2")

        #expect(try auth.storeCredentials(username: "bob", password: nil, for: id))
        #expect(try auth.credentials(for: id) == HTTPCredentials(user: "bob", password: ""))
        #expect(try auth.storeCredentials(username: nil, password: "x", for: UUID()) == false)

        try auth.setProxyPassword("proxy-secret")
        #expect(try auth.proxyPassword() == "proxy-secret")
        var settings = ProxySettings()
        settings.kind = .https
        settings.host = "p.local"
        settings.port = 8443
        settings.username = "pu"
        settings.hasPassword = true
        let config = ProxyConfiguration.load(settings: settings, authentication: auth)
        #expect(config.password == "proxy-secret")
        try auth.setProxyPassword(nil)
        #expect(try auth.proxyPassword() == nil)
    }
}
