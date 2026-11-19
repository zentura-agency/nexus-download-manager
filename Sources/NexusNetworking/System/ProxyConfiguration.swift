import Foundation
import CFNetwork
import NexusCore

/// Resolved proxy configuration for ``HTTPClient`` (built from ``NexusCore/ProxySettings`` plus
/// the password stored in the Keychain).
///
/// Note: Network.framework (macOS 14+) also declares a `ProxyConfiguration` type; files that
/// import both modules should write `NexusNetworking.ProxyConfiguration`.
public struct ProxyConfiguration: Sendable, Hashable, CustomStringConvertible {
    public var kind: ProxyKind
    public var host: String
    public var port: Int
    public var username: String?
    public var password: String?

    public init(kind: ProxyKind, host: String = "", port: Int = 0, username: String? = nil, password: String? = nil) {
        self.kind = kind
        self.host = host.trimmingCharacters(in: .whitespaces)
        self.port = port
        self.username = username.flatMap { $0.isEmpty ? nil : $0 }
        self.password = password.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Builds the configuration from persisted settings. `password` comes from the Keychain
    /// (``AuthenticationManager/proxyPassword()``) and is ignored when `settings.hasPassword` is false.
    public init(settings: ProxySettings, password: String?) {
        self.init(kind: settings.kind, host: settings.host, port: settings.port,
                  username: settings.username, password: settings.hasPassword ? password : nil)
    }

    /// Loads the proxy password from `authentication` when the settings say one is stored.
    public static func load(settings: ProxySettings, authentication: AuthenticationManager) -> ProxyConfiguration {
        let password = settings.hasPassword ? (try? authentication.proxyPassword()) ?? nil : nil
        return ProxyConfiguration(settings: settings, password: password)
    }

    /// The system proxy settings (default).
    public static let system = ProxyConfiguration(kind: .system)
    /// Direct connections, bypassing any system proxy.
    public static let direct = ProxyConfiguration(kind: .none)

    /// Whether host/port are usable for an explicit proxy kind.
    public var isValid: Bool {
        switch kind {
        case .none, .system: return true
        case .http, .https, .socks5:
            return !host.isEmpty && (1...65535).contains(port) && !host.contains(where: { $0.isWhitespace || $0 == "/" })
        }
    }

    /// Value for `URLSessionConfiguration.connectionProxyDictionary`; nil means "use the system
    /// settings". Invalid explicit configurations fall back to the system settings.
    public var connectionProxyDictionary: [AnyHashable: Any]? {
        guard isValid else { return nil }
        switch kind {
        case .system:
            return nil
        case .none:
            return [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0,
                kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0,
            ]
        case .http, .https:
            return [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: host,
                kCFNetworkProxiesHTTPSPort as String: port,
            ]
        case .socks5:
            var dict: [AnyHashable: Any] = [
                kCFNetworkProxiesSOCKSEnable as String: 1,
                kCFNetworkProxiesSOCKSProxy as String: host,
                kCFNetworkProxiesSOCKSPort as String: port,
                kCFStreamPropertySOCKSVersion as String: kCFStreamSocketSOCKSVersion5 as String,
            ]
            if let username { dict[kCFStreamPropertySOCKSUser as String] = username }
            if let password { dict[kCFStreamPropertySOCKSPassword as String] = password }
            return dict
        }
    }

    /// Credential answered to proxy authentication challenges (HTTP/HTTPS proxies).
    public var credential: URLCredential? {
        guard kind == .http || kind == .https, let username, let password else { return nil }
        return URLCredential(user: username, password: password, persistence: .none)
    }

    /// Redacted (no credentials).
    public var description: String {
        switch kind {
        case .none: return "ProxyConfiguration(direct)"
        case .system: return "ProxyConfiguration(system)"
        default: return "ProxyConfiguration(\(kind.rawValue) \(host):\(port), auth: \(username != nil))"
        }
    }
}
