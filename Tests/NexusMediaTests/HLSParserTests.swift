import Foundation
import NexusCore
import Testing
@testable import NexusMedia

enum HLSFixtures {
    static let base = URL(string: "https://cdn.example.com/show/master.m3u8")!

    static let master = """
    #EXTM3U
    #EXT-X-VERSION:6
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English, main",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="audio/en.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="French",LANGUAGE="fr",AUTOSELECT=YES,URI="audio/fr.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="muxed",NAME="Main",DEFAULT=YES
    #EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2",AUDIO="aud"
    https://other.example.net/360/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=5000000,AVERAGE-BANDWIDTH=4500000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",FRAME-RATE=29.970,AUDIO="aud"
    1080/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=426x240,AUDIO="muxed"

    ../240/index.m3u8?token=a,b
    #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=90000,URI="iframes.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=64000,CODECS="mp4a.40.2"
    audio-only.m3u8
    """

    static let tsMedia = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-TARGETDURATION:10
    #EXT-X-MEDIA-SEQUENCE:7
    #EXT-X-KEY:METHOD=NONE
    #EXTINF:9.5,first, with comma
    seg0.ts
    #EXTINF:10.0,
    /abs/seg1.ts
    #EXT-X-DISCONTINUITY
    #EXTINF:4.25,
    https://other.example.net/seg2.ts
    #EXT-X-ENDLIST
    """

    static let byteRangeMedia = """
    #EXTM3U
    #EXT-X-VERSION:4
    #EXT-X-TARGETDURATION:4
    #EXT-X-PLAYLIST-TYPE:VOD
    #EXTINF:4,
    #EXT-X-BYTERANGE:1000@0
    all.ts
    #EXTINF:4,
    #EXT-X-BYTERANGE:500
    all.ts
    #EXTINF:2,
    #EXT-X-BYTERANGE:250@2000
    all.ts
    #EXT-X-ENDLIST
    """

    static let fmp4Media = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-TARGETDURATION:6
    #EXT-X-MAP:URI="init.mp4",BYTERANGE="720@0"
    #EXTINF:6.0,
    seg-1.m4s
    #EXTINF:6.0,
    seg-2.m4s
    #EXT-X-DISCONTINUITY
    #EXT-X-MAP:URI="init2.mp4"
    #EXTINF:3.0,
    seg-3.m4s
    #EXT-X-ENDLIST
    """
}

@Suite("HLS attribute lists")
struct HLSAttributeListTests {
    @Test("Quoted values may contain commas and equals signs")
    func quoted() {
        let a = HLSAttributeList(parsing: #"BANDWIDTH=100,CODECS="avc1.4d401e,mp4a.40.2",NAME="a=b, c",RESOLUTION=640x360"#)
        #expect(a.integer("BANDWIDTH") == 100)
        #expect(a["CODECS"] == "avc1.4d401e,mp4a.40.2")
        #expect(a["name"] == "a=b, c")
        #expect(a.resolution()?.width == 640)
        #expect(a.resolution()?.height == 360)
    }

    @Test("Malformed pairs are skipped")
    func malformed() {
        let a = HLSAttributeList(parsing: #"JUNK,=x,KEY=1,"stray",OTHER="unterminated"#)
        #expect(a.integer("KEY") == 1)
        #expect(a["OTHER"] == "unterminated")
    }
}

@Suite("HLS parser")
struct HLSParserTests {
    @Test("Master playlist: variants, attributes, audio groups and URI resolution")
    func master() throws {
        let master = try HLSParser.parseMaster(HLSFixtures.master, baseURL: HLSFixtures.base)
        #expect(master.variants.count == 4) // I-frame playlist ignored
        let v360 = master.variants[0]
        #expect(v360.url.absoluteString == "https://other.example.net/360/index.m3u8")
        #expect(v360.bandwidth == 1_500_000)
        #expect(v360.width == 640 && v360.height == 360)
        #expect(v360.codecs == "avc1.4d401e,mp4a.40.2")

        let v1080 = master.variants[1]
        #expect(v1080.url.absoluteString == "https://cdn.example.com/show/1080/index.m3u8")
        #expect(v1080.averageBandwidth == 4_500_000)
        #expect(v1080.frameRate == 29.97)
        #expect(v1080.audioGroupID == "aud")

        #expect(master.variants[2].url.absoluteString == "https://cdn.example.com/240/index.m3u8?token=a,b")

        let audio = try #require(master.audioRendition(forGroup: "aud"))
        #expect(audio.name == "English, main")
        #expect(audio.language == "en")
        #expect(audio.url?.absoluteString == "https://cdn.example.com/show/audio/en.m3u8")
        #expect(master.audioRendition(forGroup: "muxed") == nil) // muxed audio has no URI
        #expect(master.bestVariant?.height == 1080)
    }

    @Test("Media playlist: durations, relative/absolute URIs, discontinuities")
    func media() throws {
        let p = try HLSParser.parseMedia(HLSFixtures.tsMedia, baseURL: HLSFixtures.base)
        #expect(p.segments.count == 3)
        #expect(p.totalDuration == 23.75)
        #expect(p.mediaSequence == 7)
        #expect(p.segments[0].sequenceNumber == 7)
        #expect(p.segments[0].url.absoluteString == "https://cdn.example.com/show/seg0.ts")
        #expect(p.segments[1].url.absoluteString == "https://cdn.example.com/abs/seg1.ts")
        #expect(p.segments[2].url.absoluteString == "https://other.example.net/seg2.ts")
        #expect(p.segments[2].discontinuity)
        #expect(!p.segments[1].discontinuity)
        #expect(!p.usesFragmentedMP4)
        #expect(p.hasEndList)
    }

    @Test("BYTERANGE with explicit and implicit offsets")
    func byteRange() throws {
        let p = try HLSParser.parseMedia(HLSFixtures.byteRangeMedia, baseURL: HLSFixtures.base)
        #expect(p.segments.map(\.byteRange) == [
            ByteRange(start: 0, end: 999), ByteRange(start: 1000, end: 1499), ByteRange(start: 2000, end: 2249),
        ])
        #expect(p.declaredByteSize == 1750)
        #expect(p.playlistType == "VOD")
    }

    @Test("EXT-X-MAP applies to following segments and changes after a discontinuity")
    func map() throws {
        let p = try HLSParser.parseMedia(HLSFixtures.fmp4Media, baseURL: HLSFixtures.base)
        #expect(p.usesFragmentedMP4)
        let first = try #require(p.segments[0].map)
        #expect(first.url.absoluteString == "https://cdn.example.com/show/init.mp4")
        #expect(first.byteRange == ByteRange(start: 0, end: 719))
        #expect(p.segments[1].map == first)
        #expect(p.segments[2].map?.url.lastPathComponent == "init2.mp4")
        #expect(p.segments[2].map?.byteRange == nil)
    }

    @Test("parse() distinguishes master and media playlists; CRLF and BOM tolerated")
    func detection() throws {
        let crlf = "\u{FEFF}" + HLSFixtures.tsMedia.replacingOccurrences(of: "\n", with: "\r\n")
        guard case .media(let media) = try HLSParser.parse(crlf, baseURL: HLSFixtures.base) else {
            Issue.record("expected media playlist"); return
        }
        #expect(media.segments.count == 3)
        guard case .master = try HLSParser.parse(HLSFixtures.master, baseURL: HLSFixtures.base) else {
            Issue.record("expected master playlist"); return
        }
    }

    @Test("Non-playlists and malformed tags are rejected")
    func invalid() {
        #expect(throws: NexusError.self) { try HLSParser.parse("<html></html>", baseURL: HLSFixtures.base) }
        #expect(throws: NexusError.self) {
            try HLSParser.parseMedia("#EXTM3U\n#EXTINF:abc,\nseg.ts\n#EXT-X-ENDLIST", baseURL: HLSFixtures.base)
        }
        #expect(throws: NexusError.self) {
            try HLSParser.parseMedia("#EXTM3U\n#EXT-X-ENDLIST", baseURL: HLSFixtures.base)
        }
    }

    @Test("Live playlists (no ENDLIST) are unsupported")
    func live() {
        let live = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\na.ts\n#EXTINF:6,\nb.ts\n"
        #expect(throws: NexusError.unsupported("live streams")) { try HLSParser.parseMedia(live, baseURL: HLSFixtures.base) }
        let event = "#EXTM3U\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXTINF:6,\na.ts\n"
        #expect(throws: NexusError.unsupported("live streams")) { try HLSParser.parseMedia(event, baseURL: HLSFixtures.base) }
    }

    @Test("Encrypted playlists are rejected as protected content",
          arguments: [
              #"#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/k1",IV=0x1234"#,
              #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="key.bin",KEYFORMAT="identity""#,
              #"#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI="data:text/plain;base64,AAAA""#,
              #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://fairplay-key-id",KEYFORMAT="com.apple.streamingkeydelivery""#,
              #"#EXT-X-KEY:URI="skd://no-method""#,
          ])
    func encrypted(keyLine: String) {
        let playlist = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nclear.ts\n\(keyLine)\n#EXTINF:6,\nenc.ts\n#EXT-X-ENDLIST\n"
        #expect {
            try HLSParser.parse(playlist, baseURL: HLSFixtures.base)
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
    }

    @Test("Encrypted live playlists report protection, not liveness")
    func encryptedLive() {
        let playlist = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:6,\na.ts\n"
        #expect {
            try HLSParser.parseMedia(playlist, baseURL: HLSFixtures.base)
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
    }

    @Test("EXT-X-SESSION-KEY in a master playlist is rejected")
    func sessionKey() {
        let master = HLSFixtures.master.replacingOccurrences(
            of: "#EXT-X-INDEPENDENT-SEGMENTS",
            with: #"#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="skd://session",KEYFORMAT="com.apple.streamingkeydelivery""#)
        #expect {
            try HLSParser.parse(master, baseURL: HLSFixtures.base)
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
    }

    @Test("Segment count is capped")
    func segmentCap() {
        var text = "#EXTM3U\n#EXT-X-TARGETDURATION:1\n"
        for i in 0...MediaLimits.maxSegments { text += "#EXTINF:1,\ns\(i).ts\n" }
        text += "#EXT-X-ENDLIST\n"
        #expect(throws: NexusError.self) { try HLSParser.parseMedia(text, baseURL: HLSFixtures.base) }
    }
}
