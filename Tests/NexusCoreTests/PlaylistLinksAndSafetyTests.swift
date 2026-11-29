import Foundation
import Testing
@testable import NexusCore

@Suite("Site engine pages and playlists")
struct SiteEnginePageTests {
    @Test("Any other site's page is accepted for the site engine; named sites and odd addresses aren't")
    func webPages() {
        let ok = ["https://www.ted.com/talks/some_talk#t=10", "http://news.example.org/story?id=7", "https://vimeo.com/76979871"]
        for raw in ok {
            let match = SitePageClassifier.webPage(URL(string: raw)!)
            #expect(match?.site == .web, "\(raw)")
            #expect(match?.canonicalURL.fragment == nil, "the fragment is dropped")
        }
        #expect(SitePageClassifier.webPage(URL(string: "https://www.youtube.com/@NASA")!) == nil, "named sites go through classify")
        #expect(SitePageClassifier.webPage(URL(string: "ftp://example.com/x")!) == nil)
        #expect(SitePageClassifier.webPage(URL(string: "https://user:pw@example.com/")!) == nil)
        #expect(SitePageClassifier.pageForSiteEngine(URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!)?.site == .youtube)
        #expect(SitePageClassifier.pageForSiteEngine(URL(string: "https://www.ted.com/talks/x")!)?.site == .web)
    }

    @Test("Playlist, channel and album addresses on YouTube and Dailymotion")
    func playlists() {
        let cases: [(String, String?)] = [
            ("https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf", "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"),
            ("https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf&index=3", "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"),
            ("https://m.youtube.com/@NASA", "https://www.youtube.com/@NASA/videos"),
            ("https://www.youtube.com/@NASA/shorts", "https://www.youtube.com/@NASA/shorts"),
            ("https://www.youtube.com/channel/UCLA_DiR1FfKNvjuUpBHmylQ", "https://www.youtube.com/channel/UCLA_DiR1FfKNvjuUpBHmylQ/videos"),
            ("https://www.dailymotion.com/playlist/x6hynp", "https://www.dailymotion.com/playlist/x6hynp"),
            ("https://www.youtube.com/watch?v=jNQXAC9IVRw&list=RDjNQXAC9IVRw", nil),   // a mix changes every visit
            ("https://www.youtube.com/@NASA/community", nil),
            ("https://www.youtube.com/watch?v=jNQXAC9IVRw", nil),
            ("https://youtu.be/jNQXAC9IVRw?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf", nil),
            ("https://example.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf", nil),
        ]
        for (raw, expected) in cases {
            #expect(SitePageClassifier.playlist(URL(string: raw)!)?.canonicalURL.absoluteString == expected, "\(raw)")
        }
        // A playlist address isn't "a page that isn't a single video".
        #expect(SitePageClassifier.siteWithoutSingleVideo(URL(string: "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")!) == .youtube)
    }

    @Test("The app and the extension read playlist addresses the same way (shared table)")
    func sharedPlaylistTable() throws {
        struct Table: Decodable {
            struct Case: Decodable { let url: String; let canonical: String? }
            let cases: [Case]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BrowserExtensions/tests/site-playlist-urls.json")
        let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: file))
        #expect(table.cases.count >= 15)
        for c in table.cases {
            #expect(SitePageClassifier.playlist(URL(string: c.url)!)?.canonicalURL.absoluteString == c.canonical, "\(c.url)")
        }
    }

    @Test("LinkedIn is a named site whose session can be used; other sites never get one")
    func siteKinds() {
        #expect(SiteKind.linkedin.cookieDomains == [".linkedin.com"])
        #expect(SiteKind.web.cookieDomains.isEmpty)
        #expect(!SiteKind.named.contains(.web))
    }
}

@Suite("Page link extractor")
struct PageLinkExtractorTests {
    let page = URL(string: "https://files.example.net/TV/Show%20(2020)/Season%2001/")!

    @Test("Apache and nginx listings: files only, no folders, parent or sort links")
    func autoindex() {
        let html = """
        <html><head><title>Index of /TV/Show (2020)/Season 01</title></head><body>
        <a href="?C=N;O=D">Name</a> <a href="?C=M;O=A">Last modified</a>
        <a href="/TV/Show%20(2020)/">Parent Directory</a>
        <a href="Extras/">Extras/</a>
        <a href="Show%20-%20S01E01%20%5B1080p%5D.mp4">Show - S01E01 [1080p].mp4</a>
        <a href='Show%20-%20S01E02%20%5B1080p%5D.mp4'>two</a>
        <a href=Show-S01E03.mkv>three</a>
        <a href="Show%20-%20S01E01%20%5B1080p%5D.mp4">again</a>
        <a href="subs/Show.S01E01.srt">sub</a>
        <a href="index.html">index</a>
        <a href="https://other.example.com/ad.zip">ad</a>
        <a href="mailto:x@example.com">mail</a> <a href="javascript:void(0)">js</a> <a href="#top">top</a>
        </body></html>
        """
        let links = PageLinkExtractor.fileLinks(inHTML: html, pageURL: page)
        #expect(links.map(PageLinkExtractor.fileName) == [
            "Show - S01E01 [1080p].mp4", "Show - S01E02 [1080p].mp4", "Show-S01E03.mkv", "Show.S01E01.srt",
        ])
        #expect(links.allSatisfy { $0.host == "files.example.net" })
        #expect(PageLinkExtractor.fileLinks(inHTML: html, pageURL: page, sameHostOnly: false).contains { $0.host == "other.example.com" })
        #expect(PageLinkExtractor.folderName(for: page) == "Season 01")
    }

    @Test("h5ai's list for browsers without JavaScript, entities, absolute paths and <base>")
    func h5aiAndBase() {
        let html = """
        <base href="https://files.example.net/TV/">
        <div id="fallback"><table>
        <tr><td><a href="/TV/Show%20(2020)/Season%2001/Episode%201.mp4">Episode 1.mp4</a></td><td>704.4 MB</td></tr>
        <tr><td><a href="Show%20(2020)/Season%2001/Episode%202.mp4?dl=1&amp;x=2">Episode 2.mp4</a></td></tr>
        <tr><td><a href="&#47;TV&#47;Notes.txt">Notes</a></td></tr>
        </table></div>
        """
        let links = PageLinkExtractor.fileLinks(inHTML: html, pageURL: page)
        #expect(links.map(\.absoluteString) == [
            "https://files.example.net/TV/Show%20(2020)/Season%2001/Episode%201.mp4",
            "https://files.example.net/TV/Show%20(2020)/Season%2001/Episode%202.mp4?dl=1&x=2",
            "https://files.example.net/TV/Notes.txt",
        ])
    }

    @Test("File link rules")
    func fileRules() {
        #expect(PageLinkExtractor.isFileLink(URL(string: "https://e.com/a/b.zip")!))
        #expect(!PageLinkExtractor.isFileLink(URL(string: "https://e.com/a/")!))
        #expect(!PageLinkExtractor.isFileLink(URL(string: "https://e.com/a/page.php?id=1")!))
        #expect(!PageLinkExtractor.isFileLink(URL(string: "https://e.com/a/readme")!))
        #expect(PageLinkExtractor.fileExtension(of: URL(string: "https://e.com/A.MP4")!) == "mp4")
    }

    @Test("Known file types: what ⌘N leaves to Download instead of offering Find Videos on This Page")
    func knownFileTypes() {
        let files = ["https://e.com/Setup.dmg", "https://e.com/a/b.zip", "https://e.com/src/nexus-1.0.tar.gz", "https://e.com/Talk.MP4?x=1",
                     "https://e.com/song.flac", "https://e.com/report.pdf", "https://e.com/budget.xlsm", "https://e.com/IMG_1.HEIC",
                     "https://e.com/ubuntu.iso", "https://e.com/linux.torrent", "https://e.com/App.msix", "https://e.com/My%20Song.mp3",
                     "https://e.com/subs/Show.S01E01.srt"]
        for raw in files {
            #expect(PageLinkExtractor.isKnownFileLink(URL(string: raw)!), "\(raw)")
        }
        let notFiles = ["https://e.com/", "https://e.com/a/", "https://e.com/readme", "https://e.com/page.php?id=1", "https://e.com/a.zip/",
                        "https://e.com/story.ghtml", "https://e.com/article.v2", "https://e.com/2026.11.29-news", "https://e.com/talks/v2.1",
                        "https://e.com/watch/Mr.Bean", "https://e.com/details/gd1977-05-08.sbd.hicks.4982.sbeok.shnf",
                        "https://e.com/wiki/Node.js", "https://e.com/wiki/Amazon.com",
                        "https://e.com/live/master.m3u8", "https://e.com/dash/manifest.mpd", "https://e.com/hds/manifest.f4m",
                        "https://e.com/vod/video.ism", "https://e.com/vod/video.isml"]
        for raw in notFiles {
            #expect(!PageLinkExtractor.isKnownFileLink(URL(string: raw)!), "\(raw)")
        }
        // Every built-in category's types are files; a stream playlist never is, whatever the lists hold.
        for ext in CategoryClassifier.builtIn.flatMap(\.fileExtensions) {
            #expect(PageLinkExtractor.isKnownFileLink(URL(string: "https://e.com/file.\(ext)")!), "\(ext)")
        }
        #expect(PageLinkExtractor.knownFileExtensions.isDisjoint(with: PageLinkExtractor.streamPlaylistExtensions))
        // The batch sheet's folder-page rule is unchanged: there, any extension that isn't a web page is a file.
        #expect(PageLinkExtractor.isFileLink(URL(string: "https://e.com/story.ghtml")!))
        #expect(PageLinkExtractor.isFileLink(URL(string: "https://e.com/live/master.m3u8")!))
    }
}

@Suite("Download safety")
struct DownloadSafetyTests {
    func assess(_ raw: String, name: String? = nil, known: Set<String> = [], trusted: Set<String> = []) -> SafetyAssessment {
        DownloadSafety.assess(url: URL(string: raw)!, fileName: name, knownSites: known, trustedSites: trusted)
    }

    @Test("A program from a new site asks first; from a known or well-known site, https, it doesn't")
    func programs() {
        let fresh = assess("https://download.free-tools.xyz/setup/Installer.dmg")
        #expect(fresh.level == .warning)
        #expect(fresh.kind == .program)
        #expect(fresh.site == "free-tools.xyz")
        #expect(fresh.reasons.first?.contains("haven't downloaded from before") == true)
        #expect(assess("https://download.free-tools.xyz/setup/Installer.dmg", known: ["free-tools.xyz"]).level == .none)
        #expect(assess("https://download.free-tools.xyz/setup/Installer.dmg", trusted: ["free-tools.xyz"]).level == .none)
        #expect(assess("https://github.com/owner/repo/releases/download/v1/App.dmg").level == .none, "well-known publisher")
    }

    @Test("http, bare IP addresses, look-alike names and disguised types raise the level")
    func redFlags() {
        #expect(assess("http://known.example.com/tool.pkg", known: ["example.com"]).level == .warning)
        #expect(assess("https://203.0.113.7/app.exe", known: ["203.0.113.7"]).level == .warning)
        #expect(assess("https://xn--pple-43d.com/Update.pkg", known: ["xn--pple-43d.com"]).level == .warning)
        let disguised = assess("https://mail.example.com/files/invoice.pdf.exe", known: ["example.com"])
        #expect(disguised.level == .warning)
        #expect(disguised.reasons.first?.contains("hides its real type") == true)
    }

    @Test("Archives and macro documents from new sites are a note; media and documents are fine")
    func notes() {
        #expect(assess("https://mirror.unknown-host.net/pack/files.zip").level == .caution)
        #expect(assess("https://mirror.unknown-host.net/budget.xlsm").level == .caution)
        #expect(assess("https://mirror.unknown-host.net/video.mp4").level == .none)
        #expect(assess("https://mirror.unknown-host.net/report.pdf").level == .none)
        #expect(assess("http://mirror.unknown-host.net/song.mp3").level == .none)
    }

    @Test("Registrable domains")
    func domains() {
        #expect(DownloadSafety.registrableDomain("downloads.example.co.uk") == "example.co.uk")
        #expect(DownloadSafety.registrableDomain("www.example.com") == "example.com")
        #expect(DownloadSafety.registrableDomain("fs.plus.net.bd") == "plus.net.bd")
        #expect(DownloadSafety.registrableDomain("https://cdn.example.org/x") == "example.org")
        #expect(DownloadSafety.registrableDomain("192.168.1.10") == "192.168.1.10")
        #expect(DownloadSafety.kind(ofFileName: "archive.tar.gz") == .archive)
        #expect(DownloadSafety.kind(ofFileName: "Setup.EXE") == .program)
    }

    @Test("Safety settings decode tolerantly and normalize trusted sites")
    func settings() throws {
        let json = #"{"warnRiskyDownloads":false,"trustedSites":["https://dl.example.com/x","www.foo.org",""]}"#
        let privacy = try JSONDecoder().decode(PrivacySettings.self, from: Data(json.utf8))
        #expect(privacy.warnRiskyDownloads == false)
        #expect(privacy.checkDownloadedPrograms == true)
        #expect(privacy.trustedSites == ["example.com", "foo.org"])
    }
}
