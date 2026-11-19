import CLibtorrentBridge
import Foundation
import NexusCore

/// Swift mirror of `nx_session_config` (owned strings; converted to C only for the call).
struct SessionConfig: Sendable, Hashable {
    var listenInterfaces: String
    var enableDHT = true
    var enableLSD = true
    var enableUPnP = false
    var enableNATPMP = false
    var enablePEX = true
    var dhtBootstrap = true
    var encryption: TorrentEncryptionMode = .enabled
    var downloadRateLimit: Int64 = 0
    var uploadRateLimit: Int64 = 0
    var connectionsLimit = 300
    var activeDownloads = 3
    var activeSeeds = 3
    var activeLimit = 6
    var anonymousMode = false
    var allowMultipleConnectionsPerIP = false
    var ignoreLimitsOnLocalNetwork = true
    var enableUTP = true
    var enableTCP = true
    var minReconnectTime = 0
    var proxyType: Int32 = Int32(NX_PROXY_NONE.rawValue)
    var proxyHost: String?
    var proxyPort = 0
    var proxyUsername: String?
    var proxyPassword: String?
    var state: Data?

    /// Builds the session configuration from user settings and test/runtime overrides.
    static func make(settings: TorrentSettings, proxy: ProxySettings, overrides: TorrentSessionOverrides,
                     globalDownloadOverride: Int64?, state: Data?) -> SessionConfig {
        let port = settings.listenPort
        var c = SessionConfig(listenInterfaces: overrides.listenInterfaces ?? "0.0.0.0:\(port),[::]:\(port)")
        c.enableDHT = settings.enableDHT && !overrides.disableDHT
        c.enableLSD = settings.enableLSD && !overrides.disableLSD
        c.enableUPnP = settings.enableUPnP && !overrides.disableUPnP
        c.enableNATPMP = settings.enableNATPMP && !overrides.disableNATPMP
        c.enablePEX = settings.enablePEX
        c.dhtBootstrap = c.enableDHT && !overrides.disableDHTBootstrap
        c.encryption = settings.encryption
        let limits = TorrentRateLimiter.globalLimits(settings: settings, downloadOverride: globalDownloadOverride)
        c.downloadRateLimit = limits.download
        c.uploadRateLimit = limits.upload
        c.connectionsLimit = settings.maxConnections
        c.activeDownloads = settings.maxActiveDownloads
        c.activeSeeds = settings.maxActiveSeeds
        c.activeLimit = settings.maxActiveTorrents
        c.anonymousMode = settings.anonymousMode
        c.allowMultipleConnectionsPerIP = overrides.allowMultipleConnectionsPerIP
        c.ignoreLimitsOnLocalNetwork = overrides.ignoreLimitsOnLocalNetwork
        c.enableUTP = overrides.enableUTP
        c.enableTCP = true
        c.minReconnectTime = overrides.minReconnectTime ?? 0
        if proxy.applyToTorrents, !proxy.host.isEmpty, (1...65535).contains(proxy.port) {
            switch proxy.kind {
            case .http, .https: c.proxyType = Int32(NX_PROXY_HTTP.rawValue)
            case .socks5: c.proxyType = Int32(NX_PROXY_SOCKS5.rawValue)
            case .none, .system: c.proxyType = Int32(NX_PROXY_NONE.rawValue)
            }
            if c.proxyType != Int32(NX_PROXY_NONE.rawValue) {
                c.proxyHost = proxy.host
                c.proxyPort = proxy.port
                c.proxyUsername = proxy.username.isEmpty ? nil : proxy.username
                c.proxyPassword = proxy.hasPassword ? overrides.proxyPassword?() : nil
            }
        }
        c.state = state
        return c
    }

    /// Calls `body` with a C view of this configuration; pointers are valid only inside `body`.
    func withCConfig<R>(_ body: (inout nx_session_config) throws -> R) rethrows -> R {
        let strings = CStringBag()
        defer { strings.free() }
        var c = nx_session_config()
        c.listen_interfaces = strings.add(listenInterfaces)
        c.enable_dht = enableDHT ? 1 : 0
        c.enable_lsd = enableLSD ? 1 : 0
        c.enable_upnp = enableUPnP ? 1 : 0
        c.enable_natpmp = enableNATPMP ? 1 : 0
        c.enable_pex = enablePEX ? 1 : 0
        c.dht_bootstrap = dhtBootstrap ? 1 : 0
        switch encryption {
        case .enabled: c.encryption = Int32(NX_ENC_ENABLED.rawValue)
        case .forced: c.encryption = Int32(NX_ENC_FORCED.rawValue)
        case .disabled: c.encryption = Int32(NX_ENC_DISABLED.rawValue)
        }
        c.download_rate_limit = TorrentRateLimiter.clamp(downloadRateLimit)
        c.upload_rate_limit = TorrentRateLimiter.clamp(uploadRateLimit)
        c.connections_limit = Int32(clamping: connectionsLimit)
        c.active_downloads = Int32(clamping: activeDownloads)
        c.active_seeds = Int32(clamping: activeSeeds)
        c.active_limit = Int32(clamping: activeLimit)
        c.anonymous_mode = anonymousMode ? 1 : 0
        c.allow_multiple_connections_per_ip = allowMultipleConnectionsPerIP ? 1 : 0
        c.ignore_limits_on_local_network = ignoreLimitsOnLocalNetwork ? 1 : 0
        c.enable_utp = enableUTP ? 1 : 0
        c.enable_tcp = enableTCP ? 1 : 0
        c.min_reconnect_time = Int32(clamping: minReconnectTime)
        c.proxy_type = proxyType
        c.proxy_host = strings.add(proxyHost)
        c.proxy_port = Int32(clamping: proxyPort)
        c.proxy_username = strings.add(proxyUsername)
        c.proxy_password = strings.add(proxyPassword)
        if let state, !state.isEmpty {
            return try state.withUnsafeBytes { raw in
                c.state = raw.bindMemory(to: UInt8.self).baseAddress
                c.state_len = raw.count
                return try body(&c)
            }
        }
        return try body(&c)
    }
}

/// Owns strdup'ed C strings for the duration of a bridge call.
final class CStringBag {
    private var pointers: [UnsafeMutablePointer<CChar>] = []

    func add(_ s: String?) -> UnsafePointer<CChar>? {
        guard let s, let p = strdup(s) else { return nil }
        pointers.append(p)
        return UnsafePointer(p)
    }

    func free() {
        for p in pointers { Foundation.free(p) }
        pointers.removeAll()
    }
}
