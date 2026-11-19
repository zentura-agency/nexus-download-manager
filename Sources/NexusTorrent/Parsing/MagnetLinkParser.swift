import Foundation
import NexusCore

/// Parses and validates magnet URIs (BEP 9, BEP 53 `so=`, BitTorrent v2 `btmh`).
///
/// Supported parameters: `xt` (`urn:btih:` 40-hex or 32-char base32, `urn:btmh:1220` +
/// 64-hex), `dn`, `tr` (repeatable; invalid trackers are dropped), `ws`, `xl`,
/// `so` (indices and ranges such as `0,2,4-6`) and `x.pe` (`host:port`).
/// Numbered variants such as `xt.1` / `tr.2` are accepted.
public enum MagnetLinkParser {
    public static let maxLength = 64 * 1024
    /// Upper bound on expanded `so=` indices.
    public static let maxSelectedFiles = 100_000

    public static func parse(_ input: String) throws -> MagnetLink {
        let uri = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard uri.count <= maxLength else { throw NexusError.invalidMagnet("URI too long") }
        guard uri.lowercased().hasPrefix("magnet:?") else { throw NexusError.invalidMagnet("not a magnet URI") }
        let query = uri.dropFirst("magnet:?".count)

        var v1: String?
        var v2: String?
        var name: String?
        var trackers: [String] = []
        var webSeeds: [String] = []
        var exactLength: Int64?
        var selectOnly: [Int]?
        var peers: [String] = []

        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = baseKey(String(parts[0]).lowercased())
            let rawValue = String(parts[1])
            guard let value = decode(rawValue) else { throw NexusError.invalidMagnet("bad percent-encoding in \(key)") }
            switch key {
            case "xt":
                let lower = value.lowercased()
                if lower.hasPrefix("urn:btih:") {
                    let hash = String(value.dropFirst("urn:btih:".count))
                    guard let hex = parseBTIH(hash) else { throw NexusError.invalidMagnet("invalid btih info-hash") }
                    if let existing = v1, existing != hex { throw NexusError.invalidMagnet("conflicting btih values") }
                    v1 = hex
                } else if lower.hasPrefix("urn:btmh:") {
                    let mh = String(lower.dropFirst("urn:btmh:".count))
                    guard mh.hasPrefix("1220"), mh.count == 68, isHex(mh) else {
                        throw NexusError.invalidMagnet("invalid btmh multihash (expected 1220 + 64 hex)")
                    }
                    let hex = String(mh.dropFirst(4))
                    if let existing = v2, existing != hex { throw NexusError.invalidMagnet("conflicting btmh values") }
                    v2 = hex
                }
            case "dn":
                name = value.isEmpty ? nil : value
            case "tr":
                if TrackerURLValidator.isValid(value), !trackers.contains(value) { trackers.append(value) }
            case "ws":
                if let u = URL(string: value), let s = u.scheme?.lowercased(), s == "http" || s == "https",
                   u.host?.isEmpty == false, !webSeeds.contains(value) {
                    webSeeds.append(value)
                }
            case "xl":
                guard let n = Int64(value), n >= 0 else { throw NexusError.invalidMagnet("invalid xl") }
                exactLength = n
            case "so":
                selectOnly = try parseSelectOnly(value)
            case "x.pe":
                guard let peer = normalizePeer(value) else { throw NexusError.invalidMagnet("invalid x.pe peer") }
                if !peers.contains(peer) { peers.append(peer) }
            default:
                continue
            }
        }
        guard v1 != nil || v2 != nil else { throw NexusError.invalidMagnet("missing xt=urn:btih or urn:btmh") }
        return MagnetLink(infoHashV1: v1, infoHashV2: v2, displayName: name, trackers: trackers,
                          webSeeds: webSeeds, exactLength: exactLength, selectOnly: selectOnly,
                          peers: peers, uri: uri)
    }

    /// Builds a magnet URI for a known torrent (used to persist a fallback source).
    public static func makeURI(infoHashV1: String?, infoHashV2: String?, name: String?, trackers: [String]) -> String {
        var parts: [String] = []
        if let v1 = infoHashV1 { parts.append("xt=urn:btih:\(v1)") }
        if let v2 = infoHashV2 { parts.append("xt=urn:btmh:1220\(v2)") }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        if let n = name, let e = n.addingPercentEncoding(withAllowedCharacters: allowed) { parts.append("dn=\(e)") }
        for t in trackers {
            if let e = t.addingPercentEncoding(withAllowedCharacters: allowed) { parts.append("tr=\(e)") }
        }
        return "magnet:?" + parts.joined(separator: "&")
    }

    // MARK: - Helpers

    /// "xt.1" -> "xt", "tr.2" -> "tr"; other keys unchanged.
    private static func baseKey(_ key: String) -> String {
        for base in ["xt", "tr", "ws"] where key.hasPrefix(base + ".") {
            let suffix = key.dropFirst(base.count + 1)
            if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) { return base }
        }
        return key
    }

    private static func decode(_ s: String) -> String? {
        s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }

    private static func isHex(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
    }

    /// 40 hex chars or 32 base32 chars -> lowercase hex.
    static func parseBTIH(_ s: String) -> String? {
        if s.count == 40, isHex(s) { return s.lowercased() }
        if s.count == 32, let bytes = base32Decode(s), bytes.count == 20 {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return nil
    }

    /// RFC 4648 base32 (case-insensitive, no padding).
    static func base32Decode(_ s: String) -> [UInt8]? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
        var lookup = [Int8](repeating: -1, count: 256)
        for (i, c) in alphabet.enumerated() {
            lookup[Int(c)] = Int8(i)
            lookup[Int(c | 0x20)] = Int8(i)  // lowercase letters (digits unaffected: '2'|0x20 == '2')
        }
        var buffer: UInt32 = 0
        var bits = 0
        var out: [UInt8] = []
        for c in s.utf8 {
            let v = lookup[Int(c)]
            guard v >= 0 else { return nil }
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> UInt32(bits)) & 0xff))
            }
        }
        return out
    }

    /// "0,2,4-6" -> [0, 2, 4, 5, 6] (sorted, unique).
    static func parseSelectOnly(_ value: String) throws -> [Int] {
        var result = Set<Int>()
        for item in value.split(separator: ",", omittingEmptySubsequences: true) {
            let t = item.trimmingCharacters(in: .whitespaces)
            if let dash = t.firstIndex(of: "-") {
                guard let a = Int(t[..<dash]), let b = Int(t[t.index(after: dash)...]), a >= 0, b >= a else {
                    throw NexusError.invalidMagnet("invalid so range \(t)")
                }
                guard b - a < maxSelectedFiles, result.count + (b - a + 1) <= maxSelectedFiles else {
                    throw NexusError.invalidMagnet("so range too large")
                }
                for i in a...b { result.insert(i) }
            } else {
                guard let n = Int(t), n >= 0 else { throw NexusError.invalidMagnet("invalid so index \(t)") }
                result.insert(n)
                guard result.count <= maxSelectedFiles else { throw NexusError.invalidMagnet("so list too large") }
            }
        }
        guard !result.isEmpty else { throw NexusError.invalidMagnet("empty so list") }
        return result.sorted()
    }

    /// Accepts "host:port" and "[v6]:port"; returns the normalized form or nil.
    static func normalizePeer(_ value: String) -> String? {
        let v = value.trimmingCharacters(in: .whitespaces)
        let host: String
        let portString: Substring
        if v.hasPrefix("[") {
            guard let close = v.firstIndex(of: "]"), v.index(after: close) < v.endIndex,
                  v[v.index(after: close)] == ":" else { return nil }
            host = String(v[v.index(after: v.startIndex)..<close])
            portString = v[v.index(close, offsetBy: 2)...]
            guard !host.isEmpty, host.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
        } else {
            guard let colon = v.lastIndex(of: ":") else { return nil }
            host = String(v[..<colon])
            portString = v[v.index(after: colon)...]
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
            guard !host.isEmpty, host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        }
        guard let port = Int(portString), (1...65535).contains(port) else { return nil }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
}
