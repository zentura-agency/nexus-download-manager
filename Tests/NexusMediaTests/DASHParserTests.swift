import Foundation
import NexusCore
import Testing
@testable import NexusMedia

enum DASHFixtures {
    static let manifestURL = URL(string: "https://cdn.example.com/dash/manifest.mpd")!

    static let numberTemplate = """
    <?xml version="1.0" encoding="UTF-8"?>
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT0H0M20.000S" minBufferTime="PT2S">
      <BaseURL>https://media.example.com/content/</BaseURL>
      <Period id="p0">
        <AdaptationSet mimeType="video/mp4" contentType="video" segmentAlignment="true">
          <SegmentTemplate timescale="1000" duration="4000" startNumber="1"
                           initialization="$RepresentationID$/init.mp4" media="$RepresentationID$/seg-$Number%05d$.m4s"/>
          <Representation id="v1080" bandwidth="4000000" width="1920" height="1080" codecs="avc1.640028"/>
          <Representation id="v720" bandwidth="2000000" width="1280" height="720" codecs="avc1.4d401f">
            <BaseURL>hd/</BaseURL>
          </Representation>
        </AdaptationSet>
        <AdaptationSet mimeType="audio/mp4" lang="en">
          <SegmentTemplate timescale="48000" duration="192000"
                           initialization="audio/$Bandwidth$/init.mp4" media="audio/$Bandwidth$/$Number$.m4s"/>
          <Representation id="a128" bandwidth="128000" codecs="mp4a.40.2"/>
          <Representation id="a64" bandwidth="64000" codecs="mp4a.40.2"/>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let timeline = """
    <?xml version="1.0"?>
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT30S">
      <Period>
        <AdaptationSet contentType="video" mimeType="video/mp4">
          <Representation id="v" bandwidth="1000000" width="854" height="480">
            <SegmentTemplate timescale="90000" startNumber="10"
                             initialization="init-$RepresentationID$.mp4" media="chunk-$RepresentationID$-$Time$-$Number$.m4s">
              <SegmentTimeline>
                <S t="0" d="180000" r="2"/>
                <S d="90000"/>
                <S t="900000" d="180000" r="-1"/>
              </SegmentTimeline>
            </SegmentTemplate>
          </Representation>
        </AdaptationSet>
        <AdaptationSet contentType="audio" mimeType="audio/mp4">
          <SegmentTemplate timescale="1000" media="a/$Number$.m4s" initialization="a/init.mp4">
            <SegmentTimeline>
              <S t="0" d="5000" r="-1"/>
              <S t="20000" d="10000"/>
            </SegmentTimeline>
          </SegmentTemplate>
          <Representation id="a" bandwidth="96000" codecs="mp4a.40.2"/>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let segmentBase = """
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT1M2.5S">
      <BaseURL>media/</BaseURL>
      <Period>
        <AdaptationSet mimeType="video/mp4">
          <Representation id="1" bandwidth="500000" width="640" height="360" codecs="avc1.42c01e">
            <BaseURL>video-360.mp4</BaseURL>
            <SegmentBase indexRange="800-1200"><Initialization range="0-799"/></SegmentBase>
          </Representation>
        </AdaptationSet>
        <AdaptationSet mimeType="audio/mp4">
          <Representation id="2" bandwidth="64000" codecs="mp4a.40.2">
            <BaseURL>audio.m4a</BaseURL>
            <SegmentBase/>
          </Representation>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let segmentList = """
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT8S">
      <Period>
        <AdaptationSet mimeType="video/mp4">
          <Representation id="v" bandwidth="300000" height="240" width="320">
            <BaseURL>https://media.example.com/list/video.mp4</BaseURL>
            <SegmentList duration="4">
              <Initialization sourceURL="init.mp4"/>
              <SegmentURL media="s1.m4s"/>
              <SegmentURL mediaRange="100-199"/>
            </SegmentList>
          </Representation>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let protected = """
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" xmlns:cenc="urn:mpeg:cenc:2013" type="static" mediaPresentationDuration="PT10S">
      <Period>
        <AdaptationSet mimeType="video/mp4">
          <ContentProtection schemeIdUri="urn:mpeg:dash:mp4protection:2011" value="cenc" cenc:default_KID="10000000-1000-1000-1000-100000000001"/>
          <ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"><cenc:pssh>AAAANHBzc2g=</cenc:pssh></ContentProtection>
          <SegmentTemplate timescale="1" duration="2" media="$Number$.m4s" initialization="init.mp4"/>
          <Representation id="v" bandwidth="100000" height="240"/>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let playReadyOnRepresentation = """
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT10S">
      <Period><AdaptationSet mimeType="audio/mp4">
        <Representation id="a" bandwidth="64000">
          <ContentProtection schemeIdUri="urn:uuid:9a04f079-9840-4286-ab92-e65be0885f95"/>
        </Representation>
      </AdaptationSet></Period>
    </MPD>
    """

    static let dynamic = """
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="dynamic" availabilityStartTime="2024-01-01T00:00:00Z">
      <Period start="PT0S"><AdaptationSet mimeType="video/mp4">
        <SegmentTemplate timescale="1" duration="2" media="$Number$.m4s"/>
        <Representation id="v" bandwidth="100000"/>
      </AdaptationSet></Period>
    </MPD>
    """
}

@Suite("ISO 8601 durations")
struct ISO8601DurationTests {
    @Test("Parses DASH durations", arguments: [
        ("PT0H0M20.000S", 20.0), ("PT1M2.5S", 62.5), ("PT30S", 30.0), ("P1DT1H", 90_000.0),
        ("PT0.5S", 0.5), ("P0Y0M0DT0H3M30.000S", 210.0), ("PT2H", 7_200.0),
    ])
    func valid(text: String, seconds: Double) {
        #expect(ISO8601Duration.seconds(from: text) == seconds)
    }

    @Test("Rejects malformed durations", arguments: ["", "P", "PT", "T30S", "PT30", "PTxS", "P1H", "PT1D", "-PT5S"])
    func invalid(text: String) {
        #expect(ISO8601Duration.seconds(from: text) == nil)
    }
}

@Suite("DASH template identifiers")
struct DASHTemplateExpanderTests {
    let values = DASHTemplateExpander.Values(representationID: "video-1", bandwidth: 128_000, number: 42, time: 90_000)

    @Test("Substitutes identifiers with and without width formatting")
    func substitution() throws {
        #expect(try DASHTemplateExpander.expand("$RepresentationID$/$Number$.m4s", values: values) == "video-1/42.m4s")
        #expect(try DASHTemplateExpander.expand("seg-$Number%05d$.m4s", values: values) == "seg-00042.m4s")
        #expect(try DASHTemplateExpander.expand("t$Time$-$Time%012d$", values: values) == "t90000-000000090000")
        #expect(try DASHTemplateExpander.expand("$Bandwidth$/x$$y", values: values) == "128000/x$y")
        #expect(try DASHTemplateExpander.expand("no-identifiers.mp4", values: values) == "no-identifiers.mp4")
        #expect(try DASHTemplateExpander.expand("$Number%02d$", values: values) == "42") // wider than format
    }

    @Test("Rejects unknown identifiers, missing values and unterminated tokens")
    func errors() {
        #expect(throws: NexusError.self) { try DASHTemplateExpander.expand("$SubNumber$", values: values) }
        #expect(throws: NexusError.self) { try DASHTemplateExpander.expand("$Number", values: values) }
        #expect(throws: NexusError.self) {
            try DASHTemplateExpander.expand("$Time$", values: .init(representationID: "x"))
        }
        #expect(throws: NexusError.self) { try DASHTemplateExpander.expand("$Number%s$", values: values) }
    }
}

@Suite("DASH parser")
struct DASHParserTests {
    private func parse(_ xml: String) throws -> DASHManifest {
        try DASHParser.parse(Data(xml.utf8), manifestURL: DASHFixtures.manifestURL)
    }

    @Test("SegmentTemplate with $Number%05d$, $RepresentationID$, $Bandwidth$ and BaseURL chain")
    func numberTemplate() throws {
        let m = try parse(DASHFixtures.numberTemplate)
        #expect(m.durationSeconds == 20)
        #expect(m.periods.count == 1)
        let period = m.periods[0]
        #expect(period.adaptationSets.map(\.contentType) == [.video, .audio])

        let v1080 = try #require(m.representations(withID: "v1080").first)
        #expect(v1080.height == 1080 && v1080.width == 1920 && v1080.bandwidth == 4_000_000)
        #expect(v1080.mimeType == "video/mp4" && v1080.codecs == "avc1.640028")
        let s1080 = try DASHSegmentResolver.resolve(v1080)
        #expect(s1080.initialization?.url.absoluteString == "https://media.example.com/content/v1080/init.mp4")
        #expect(s1080.media.map(\.url.lastPathComponent) == (1...5).map { String(format: "seg-%05d.m4s", $0) })
        #expect(s1080.media[0].url.absoluteString == "https://media.example.com/content/v1080/seg-00001.m4s")

        let v720 = try #require(m.representations(withID: "v720").first)
        let s720 = try DASHSegmentResolver.resolve(v720)
        #expect(s720.media.last?.url.absoluteString == "https://media.example.com/content/hd/v720/seg-00005.m4s")

        let a128 = try #require(m.representations(withID: "a128").first)
        #expect(a128.contentType == .audio && a128.language == "en")
        let sa = try DASHSegmentResolver.resolve(a128)
        #expect(sa.initialization?.url.absoluteString == "https://media.example.com/content/audio/128000/init.mp4")
        #expect(sa.media.map(\.url.lastPathComponent) == ["1.m4s", "2.m4s", "3.m4s", "4.m4s", "5.m4s"])
    }

    @Test("SegmentTimeline with t/d/r, implicit t and r=-1 (to next S and to period end)")
    func timeline() throws {
        let m = try parse(DASHFixtures.timeline)
        let v = try #require(m.representations(withID: "v").first)
        let s = try DASHSegmentResolver.resolve(v)
        #expect(s.initialization?.url.absoluteString == "https://cdn.example.com/dash/init-v.mp4")
        // 3 (r=2) + 1 + 10 (r=-1 from 900000 to 30 s × 90000).
        #expect(s.media.count == 14)
        let names = s.media.map(\.url.lastPathComponent)
        #expect(names[0] == "chunk-v-0-10.m4s")
        #expect(names[2] == "chunk-v-360000-12.m4s")
        #expect(names[3] == "chunk-v-540000-13.m4s")
        #expect(names[4] == "chunk-v-900000-14.m4s")
        #expect(names[13] == "chunk-v-2520000-23.m4s")

        let a = try #require(m.representations(withID: "a").first)
        let sa = try DASHSegmentResolver.resolve(a)
        // r=-1 repeats until the next S@t (20000): 0, 5000, 10000, 15000; then one 10 s segment.
        #expect(sa.media.map(\.url.lastPathComponent) == ["1.m4s", "2.m4s", "3.m4s", "4.m4s", "5.m4s"])
    }

    @Test("SegmentBase: the representation's BaseURL is one file")
    func segmentBase() throws {
        let m = try parse(DASHFixtures.segmentBase)
        #expect(m.durationSeconds == 62.5)
        let v = try #require(m.representations(withID: "1").first)
        #expect(v.segmentSource == .single(URL(string: "https://cdn.example.com/dash/media/video-360.mp4")!))
        let s = try DASHSegmentResolver.resolve(v)
        #expect(s.initialization == nil)
        #expect(s.media == [MediaSegmentReference(url: URL(string: "https://cdn.example.com/dash/media/video-360.mp4")!)])
        let a = try #require(m.representations(withID: "2").first)
        #expect(a.contentType == .audio)
        #expect(try DASHSegmentResolver.resolve(a).media.first?.url.lastPathComponent == "audio.m4a")
    }

    @Test("SegmentList with sourceURL and mediaRange")
    func segmentList() throws {
        let m = try parse(DASHFixtures.segmentList)
        let v = try #require(m.representations(withID: "v").first)
        let s = try DASHSegmentResolver.resolve(v)
        #expect(s.initialization?.url.absoluteString == "https://media.example.com/list/init.mp4")
        #expect(s.media.count == 2)
        #expect(s.media[0].url.absoluteString == "https://media.example.com/list/s1.m4s")
        #expect(s.media[1].url.absoluteString == "https://media.example.com/list/video.mp4")
        #expect(s.media[1].byteRange == ByteRange(start: 100, end: 199))
    }

    @Test("ContentProtection anywhere is rejected as protected content",
          arguments: [DASHFixtures.protected, DASHFixtures.playReadyOnRepresentation])
    func protectedContent(xml: String) {
        #expect {
            try parse(xml)
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
    }

    @Test("Dynamic (live) presentations are unsupported")
    func dynamic() {
        #expect(throws: NexusError.unsupported("live streams")) { try parse(DASHFixtures.dynamic) }
    }

    @Test("Malformed XML and non-MPD documents are rejected")
    func malformed() {
        #expect(throws: NexusError.self) { try parse("<MPD><Period>") }
        #expect(throws: NexusError.self) { try parse("<html><body/></html>") }
        #expect(throws: NexusError.self) { try parse("<MPD type=\"static\"/>") }
    }

    @Test("Segment count is capped for templates and timelines")
    func segmentCap() throws {
        let huge = """
        <MPD type="static" mediaPresentationDuration="PT100000S"><Period><AdaptationSet mimeType="video/mp4">
          <SegmentTemplate timescale="1" duration="1" media="$Number$.m4s"/><Representation id="v" bandwidth="1"/>
        </AdaptationSet></Period></MPD>
        """
        let m = try parse(huge)
        let v = try #require(m.representations(withID: "v").first)
        #expect(throws: NexusError.self) { try DASHSegmentResolver.resolve(v) }

        let timeline = """
        <MPD type="static" mediaPresentationDuration="PT10S"><Period><AdaptationSet mimeType="video/mp4">
          <SegmentTemplate timescale="1" media="$Time$.m4s"><SegmentTimeline><S t="0" d="1" r="9999999"/></SegmentTimeline></SegmentTemplate>
          <Representation id="v" bandwidth="1"/>
        </AdaptationSet></Period></MPD>
        """
        let mt = try parse(timeline)
        let vt = try #require(mt.representations(withID: "v").first)
        #expect(throws: NexusError.self) { try DASHSegmentResolver.resolve(vt) }
    }

    @Test("Representation-level SegmentBase overrides an inherited SegmentTemplate")
    func inheritanceOverride() throws {
        let xml = """
        <MPD type="static" mediaPresentationDuration="PT4S"><Period><AdaptationSet mimeType="video/mp4">
          <SegmentTemplate timescale="1" duration="2" media="$Number$.m4s"/>
          <Representation id="t" bandwidth="1"/>
          <Representation id="b" bandwidth="1"><BaseURL>whole.mp4</BaseURL><SegmentBase/></Representation>
        </AdaptationSet></Period></MPD>
        """
        let m = try parse(xml)
        #expect(try DASHSegmentResolver.resolve(#require(m.representations(withID: "t").first)).media.count == 2)
        #expect(try DASHSegmentResolver.resolve(#require(m.representations(withID: "b").first)).media.map(\.url.lastPathComponent) == ["whole.mp4"])
    }
}
