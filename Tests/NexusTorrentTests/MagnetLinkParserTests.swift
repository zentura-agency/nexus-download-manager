import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

@Suite("MagnetLinkParser")
struct MagnetLinkParserTests {
    let hex = "c12fe1c06bba254a9dc9f519b335aa7c1367a88a"

    @Test("hex btih with dn, multiple tr, ws, xl, so and x.pe")
    func fullMagnet() throws {
        let uri = "magnet:?xt=urn:btih:\(hex.uppercased())&dn=My+File%20Name"
            + "&tr=udp%3A%2F%2Ftracker.example.org%3A6969%2Fannounce&tr=https%3A%2F%2Ft2.example.org%2Fannounce"
            + "&tr=ftp%3A%2F%2Fbad.example.org&ws=https%3A%2F%2Fseed.example.org%2Ffile"
            + "&xl=12345&so=0,2,4-6&x.pe=10.0.0.1:6881&x.pe=%5B2001:db8::1%5D:51413"
        let m = try MagnetLinkParser.parse(uri)
        #expect(m.infoHashV1 == hex)
        #expect(m.infoHashV2 == nil)
        #expect(m.displayName == "My File Name")
        #expect(m.trackers == ["udp://tracker.example.org:6969/announce", "https://t2.example.org/announce"])
        #expect(m.webSeeds == ["https://seed.example.org/file"])
        #expect(m.exactLength == 12345)
        #expect(m.selectOnly == [0, 2, 4, 5, 6])
        #expect(m.peers == ["10.0.0.1:6881", "[2001:db8::1]:51413"])
        #expect(m.canonicalInfoHash == hex)
    }

    @Test("base32 btih decodes to the same hex")
    func base32() throws {
        // Base32 of the 20 bytes of `hex`.
        let bytes = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let start = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16) ?? 0
        }
        let b32 = base32Encode(bytes)
        #expect(b32.count == 32)
        let m = try MagnetLinkParser.parse("magnet:?xt=urn:btih:\(b32)")
        #expect(m.infoHashV1 == hex)
        let lower = try MagnetLinkParser.parse("magnet:?xt=urn:btih:\(b32.lowercased())")
        #expect(lower.infoHashV1 == hex)
    }

    @Test("btmh v2 and hybrid magnets")
    func btmh() throws {
        let v2 = String(repeating: "ab", count: 32)
        let m = try MagnetLinkParser.parse("magnet:?xt=urn:btmh:1220\(v2)&dn=x")
        #expect(m.infoHashV2 == v2)
        #expect(m.infoHashV1 == nil)
        #expect(m.canonicalInfoHash == v2)
        let hybrid = try MagnetLinkParser.parse("magnet:?xt=urn:btih:\(hex)&xt=urn:btmh:1220\(v2)")
        #expect(hybrid.infoHashV1 == hex)
        #expect(hybrid.infoHashV2 == v2)
        #expect(hybrid.canonicalInfoHash == hex)
    }

    @Test("invalid inputs are rejected", arguments: [
        "https://example.com/file.torrent",
        "magnet:?dn=no-hash",
        "magnet:?xt=urn:btih:1234",
        "magnet:?xt=urn:btih:zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",
        "magnet:?xt=urn:btih:11111111111111111111111111111111", // '1' is not base32
        "magnet:?xt=urn:btmh:1114" + String(repeating: "ab", count: 32),
        "magnet:?xt=urn:btmh:1220abcd",
        "magnet:?xt=urn:btih:c12fe1c06bba254a9dc9f519b335aa7c1367a88a&so=5-2",
        "magnet:?xt=urn:btih:c12fe1c06bba254a9dc9f519b335aa7c1367a88a&so=0-99999999",
        "magnet:?xt=urn:btih:c12fe1c06bba254a9dc9f519b335aa7c1367a88a&x.pe=10.0.0.1:99999",
        "magnet:?xt=urn:btih:c12fe1c06bba254a9dc9f519b335aa7c1367a88a&xl=-5",
        "",
    ])
    func invalid(_ uri: String) {
        #expect(throws: NexusError.self) { try MagnetLinkParser.parse(uri) }
    }

    @Test("numbered keys such as tr.1 are accepted")
    func numberedKeys() throws {
        let m = try MagnetLinkParser.parse("magnet:?xt=urn:btih:\(hex)&tr.1=http%3A%2F%2F127.0.0.1%3A1%2Fannounce")
        #expect(m.trackers == ["http://127.0.0.1:1/announce"])
    }

    @Test("tracker URL validation")
    func trackerValidation() {
        #expect(TrackerURLValidator.isValid("http://127.0.0.1:8080/announce"))
        #expect(TrackerURLValidator.isValid("udp://tracker.example.org:1337/announce"))
        #expect(!TrackerURLValidator.isValid("udp://tracker.example.org/announce"))
        #expect(!TrackerURLValidator.isValid("ftp://x.org/announce"))
        #expect(!TrackerURLValidator.isValid("http:///announce"))
        #expect(!TrackerURLValidator.isValid("http://a b.org/announce"))
        #expect(!TrackerURLValidator.isValid("http://x.org/" + String(repeating: "a", count: 2100)))
    }

    private func base32Encode(_ bytes: [UInt8]) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for b in bytes {
            buffer = (buffer << 8) | UInt32(b)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[Int((buffer >> UInt32(bits)) & 31)])
            }
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)]) }
        return out
    }
}
