import Foundation

/// Runtime overrides for the libtorrent session that are not user settings.
///
/// Production code uses the defaults (`TorrentSessionOverrides()`). Tests use
/// ``loopback()`` so sessions listen on `127.0.0.1` ephemeral ports with every discovery
/// mechanism (DHT, LSD, UPnP, NAT-PMP) disabled.
public struct TorrentSessionOverrides: Sendable {
    /// libtorrent `listen_interfaces` (e.g. `"127.0.0.1:0"`). nil = derived from settings.
    public var listenInterfaces: String?
    /// Allow several connections from one IP (required when peers share 127.0.0.1).
    public var allowMultipleConnectionsPerIP: Bool
    /// Force DHT off regardless of settings.
    public var disableDHT: Bool
    /// Keep DHT on (if enabled) but do not contact the public bootstrap nodes.
    public var disableDHTBootstrap: Bool
    public var disableLSD: Bool
    public var disableUPnP: Bool
    public var disableNATPMP: Bool
    /// When false, global rate limits also apply to LAN/loopback peers.
    public var ignoreLimitsOnLocalNetwork: Bool
    /// Enable the uTP transport (TCP is always enabled).
    public var enableUTP: Bool
    /// Seconds before libtorrent re-dials a peer it was connected to (nil = libtorrent's 60 s).
    public var minReconnectTime: Int?
    /// Interval of the stats loop (seconds, ~1 Hz by default).
    public var statsInterval: TimeInterval
    /// Interval for batched `TorrentRepository.saveStats` writes.
    public var statsPersistInterval: TimeInterval
    /// Interval for saving resume data of torrents with `need_save_resume`.
    public var resumeSaveInterval: TimeInterval
    /// Interval for persisting piece maps of downloading torrents.
    public var pieceMapPersistInterval: TimeInterval
    /// How long ``TorrentManager/shutdown()`` waits for resume data.
    public var shutdownResumeTimeout: TimeInterval
    /// Supplies the proxy password (e.g. from Keychain) when `ProxySettings.hasPassword` is set.
    public var proxyPassword: (@Sendable () -> String?)?

    public init(listenInterfaces: String? = nil,
                allowMultipleConnectionsPerIP: Bool = false,
                disableDHT: Bool = false,
                disableDHTBootstrap: Bool = false,
                disableLSD: Bool = false,
                disableUPnP: Bool = false,
                disableNATPMP: Bool = false,
                ignoreLimitsOnLocalNetwork: Bool = true,
                enableUTP: Bool = true,
                minReconnectTime: Int? = nil,
                statsInterval: TimeInterval = 1,
                statsPersistInterval: TimeInterval = 10,
                resumeSaveInterval: TimeInterval = 300,
                pieceMapPersistInterval: TimeInterval = 60,
                shutdownResumeTimeout: TimeInterval = 10,
                proxyPassword: (@Sendable () -> String?)? = nil) {
        self.listenInterfaces = listenInterfaces
        self.allowMultipleConnectionsPerIP = allowMultipleConnectionsPerIP
        self.disableDHT = disableDHT
        self.disableDHTBootstrap = disableDHTBootstrap
        self.disableLSD = disableLSD
        self.disableUPnP = disableUPnP
        self.disableNATPMP = disableNATPMP
        self.ignoreLimitsOnLocalNetwork = ignoreLimitsOnLocalNetwork
        self.enableUTP = enableUTP
        self.minReconnectTime = minReconnectTime.map { max(1, $0) }
        self.statsInterval = max(0.1, statsInterval)
        self.statsPersistInterval = max(0.1, statsPersistInterval)
        self.resumeSaveInterval = max(1, resumeSaveInterval)
        self.pieceMapPersistInterval = max(1, pieceMapPersistInterval)
        self.shutdownResumeTimeout = max(0.5, shutdownResumeTimeout)
        self.proxyPassword = proxyPassword
    }

    /// Deterministic local configuration: `127.0.0.1:0`, no DHT/LSD/UPnP/NAT-PMP,
    /// multiple connections per IP, TCP only, 1 s reconnect delay.
    public static func loopback(ignoreLimitsOnLocalNetwork: Bool = true,
                                statsInterval: TimeInterval = 0.5) -> TorrentSessionOverrides {
        TorrentSessionOverrides(listenInterfaces: "127.0.0.1:0", allowMultipleConnectionsPerIP: true,
                                disableDHT: true, disableDHTBootstrap: true, disableLSD: true,
                                disableUPnP: true, disableNATPMP: true,
                                ignoreLimitsOnLocalNetwork: ignoreLimitsOnLocalNetwork, enableUTP: false,
                                minReconnectTime: 1,
                                statsInterval: statsInterval, statsPersistInterval: 2, resumeSaveInterval: 30,
                                pieceMapPersistInterval: 10, shutdownResumeTimeout: 10)
    }
}
