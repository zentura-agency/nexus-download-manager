import CLibtorrentBridge
import Foundation
import NexusCore

/// Converts libtorrent peer rows into ``TorrentPeerInfo`` and provides IP masking for the
/// privacy setting "show peer IP addresses".
enum PeerManager {
    static func convert(_ peers: [BridgePeer], maskAddresses: Bool) -> [TorrentPeerInfo] {
        peers.map { p in
            TorrentPeerInfo(
                ip: maskAddresses ? maskIP(p.ip) : p.ip, port: p.port, client: p.client,
                connectionType: connectionType(p.connectionType), isSeed: p.isSeed, isEncrypted: p.isEncrypted,
                isIncoming: p.isIncoming, flags: p.flags, source: sourceDescription(p.source),
                progress: p.progress, downloadRate: p.downloadRate, uploadRate: p.uploadRate,
                totalDownloaded: p.totalDownload, totalUploaded: p.totalUpload)
        }
    }

    /// Comma-separated peer sources ("tracker", "dht", "pex", "lsd", "resume", "incoming";
    /// "manual" when added explicitly via connect_peer).
    static func sourceDescription(_ bits: Int32) -> String {
        var parts: [String] = []
        if bits & Int32(NX_PEER_SOURCE_TRACKER) != 0 { parts.append("tracker") }
        if bits & Int32(NX_PEER_SOURCE_DHT) != 0 { parts.append("dht") }
        if bits & Int32(NX_PEER_SOURCE_PEX) != 0 { parts.append("pex") }
        if bits & Int32(NX_PEER_SOURCE_LSD) != 0 { parts.append("lsd") }
        if bits & Int32(NX_PEER_SOURCE_RESUME) != 0 { parts.append("resume") }
        if bits & Int32(NX_PEER_SOURCE_INCOMING) != 0 { parts.append("incoming") }
        return parts.isEmpty ? "manual" : parts.joined(separator: ",")
    }

    static func connectionType(_ raw: Int32) -> PeerConnectionType {
        switch raw {
        case Int32(NX_CONN_TCP.rawValue): return .tcp
        case Int32(NX_CONN_UTP.rawValue): return .utp
        case Int32(NX_CONN_WEB_SEED.rawValue): return .webSeed
        case Int32(NX_CONN_HTTP_SEED.rawValue): return .httpSeed
        default: return .unknown
        }
    }

    /// Masks the host part: IPv4 last octet ("1.2.3.*"), IPv6 keeps the first 3 groups.
    static func maskIP(_ ip: String) -> String {
        if ip.contains(":") {
            let groups = ip.split(separator: ":", omittingEmptySubsequences: false)
            return groups.prefix(3).joined(separator: ":") + ":*"
        }
        let octets = ip.split(separator: ".")
        guard octets.count == 4 else { return "*" }
        return octets.prefix(3).joined(separator: ".") + ".*"
    }

    /// Persistable snapshot of connected peers.
    static func storedPeers(_ peers: [TorrentPeerInfo]) -> [StoredPeer] {
        peers.map { StoredPeer(ip: $0.ip, port: $0.port, client: $0.client.isEmpty ? nil : $0.client) }
    }
}
