import Foundation
import NexusCore
import Testing
@testable import NexusSiteMedia

@Suite("Site engine: playlists and pages on any site")
struct PlaylistAndWebPageEngineTests {
    let toolchain = SiteToolchain(ytDlp: URL(fileURLWithPath: "/T/y"), ytDlpVersion: "v",
                                  ffmpegDirectory: URL(fileURLWithPath: "/T/f"), runtimeDirectory: URL(fileURLWithPath: "/T/r"))

    @Test("A playlist is listed flat (pages and titles, not formats), at most 1,000 items, from its canonical address")
    func playlistArguments() throws {
        let args = try YtDlpArgumentBuilder.playlistArguments(
            pageURL: URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")!, toolchain: toolchain)
        #expect(args.contains("--flat-playlist"))
        #expect(args.contains("--yes-playlist"))
        let items = try #require(args.firstIndex(of: "--playlist-items"))
        #expect(args[items + 1] == "1:1000")
        #expect(args.last == "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")
        #expect(args[args.count - 2] == "--")
        #expect(args.contains("--ignore-config") && args.contains("--no-plugin-dirs"), "the same hardened prefix")
    }

    @Test("A page on any other site goes through the same hardened path; it is listed flat when read")
    func webPages() throws {
        let page = URL(string: "https://www.ted.com/talks/some_talk")!
        let match = try YtDlpArgumentBuilder.validatedPage(page)
        #expect(match.site == .web)
        let args = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain, flat: true)
        #expect(args.contains("--flat-playlist"))
        #expect(args.last == "https://www.ted.com/talks/some_talk")
        #expect(throws: NexusError.self) { _ = try YtDlpArgumentBuilder.validatedPage(URL(string: "file:///etc/passwd")!) }
    }

    @Test("Playlist items: a format sort and one container; unsafe values are refused")
    func playlistItemArguments() throws {
        let entry = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
        var variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: entry, outputExtension: "mp4", label: "Up to 1080p",
                                   pageURL: entry, formatSelector: "bv+ba/b/bv", mux: .ffmpeg, mergeFormat: "mp4",
                                   remuxVideo: "mp4", formatSort: "res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a")
        let args = try YtDlpArgumentBuilder.downloadArguments(pageURL: entry, selection: variant,
                                                              workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        let sort = try #require(args.firstIndex(of: "-S"))
        #expect(args[sort + 1] == "res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a")
        let remux = try #require(args.firstIndex(of: "--remux-video"))
        #expect(args[remux + 1] == "mp4")
        for bad in ["res:1080 --exec rm", "-res", "res;1080", String(repeating: "a", count: 300)] {
            variant.formatSort = bad
            #expect(throws: NexusError.self) {
                _ = try YtDlpArgumentBuilder.downloadArguments(pageURL: entry, selection: variant,
                                                               workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
            }
        }
        variant.formatSort = nil
        variant.remuxVideo = "exe"
        #expect(throws: NexusError.self) {
            _ = try YtDlpArgumentBuilder.downloadArguments(pageURL: entry, selection: variant,
                                                           workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        }
    }

    @Test("A flat playlist document: each entry's own page in order; private, deleted and foreign entries are counted, not listed")
    func playlistDocument() throws {
        let json = """
        {"_type":"playlist","id":"PLx","title":"Talks","uploader":"TED","playlist_count":6,"entries":[
         {"_type":"url","ie_key":"Youtube","id":"jNQXAC9IVRw","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Me at the zoo","duration":19},
         {"_type":"url","ie_key":"Youtube","id":"aaaaaaaaaaa","url":"https://www.youtube.com/watch?v=aaaaaaaaaaa","title":"[Private video]"},
         {"_type":"url","ie_key":"Youtube","id":"bbbbbbbbbbb","url":"https://www.youtube.com/watch?v=bbbbbbbbbbb","title":"[Deleted video]"},
         {"_type":"url","id":"x","url":"javascript:alert(1)","title":"bad"},
         {"_type":"url","ie_key":"Youtube","id":"dQw4w9WgXcQ","url":"https://www.youtube.com/shorts/dQw4w9WgXcQ","title":"","duration":"212.5"},
         {"_type":"url","id":"ext","webpage_url":"https://vimeo.com/76979871","url":"https://player.vimeo.com/x","title":"On Vimeo"}
        ]}
        """
        let root = try JSONDecoder().decode(YtDlpInfo.self, from: Data(json.utf8))
        let info = SiteMediaResolver.playlistInfo(root, site: .youtube, pageURL: URL(string: "https://www.youtube.com/playlist?list=PLx")!)
        #expect(info.title == "Talks")
        #expect(info.uploader == "TED")
        #expect(info.totalCount == 6)
        #expect(info.entries.map(\.index) == [1, 5, 6])
        #expect(info.entries.map(\.title) == ["Me at the zoo", "dQw4w9WgXcQ", "On Vimeo"])
        #expect(info.entries[1].url.absoluteString == "https://www.youtube.com/shorts/dQw4w9WgXcQ")
        #expect(info.entries[1].durationSeconds == 212.5)
        #expect(info.entries[2].url.absoluteString == "https://vimeo.com/76979871", "the page, not the player address")
        #expect(info.skippedCount == 3)
        #expect(info.entries.allSatisfy { $0.pagePosition == nil }, "every video has its own address")
    }

    @Test("Several videos on one page: each is downloaded from the page by its position; a plain link to its file names it")
    func videosWithoutTheirOwnPage() throws {
        let page = URL(string: "https://www.w3schools.com/html/html5_video.asp")!
        // What the engine lists for a page with two HTML5 players (seen live): both carry the page's address.
        let direct = """
        {"_type":"playlist","id":"html5_video","title":"HTML Video","entries":[
         {"_type":"url","id":"html5_video-1","title":"HTML Video (1)","webpage_url":"https://www.w3schools.com/html/html5_video.asp","url":"https://www.w3schools.com/html/mov_bbb.mp4"},
         {"_type":"url","id":"html5_video-2","title":"HTML Video (2)","webpage_url":"https://www.w3schools.com/html/html5_video.asp","url":"https://www.w3schools.com/html/movie.mp4"}
        ]}
        """
        let listed = SiteMediaResolver.playlistInfo(try JSONDecoder().decode(YtDlpInfo.self, from: Data(direct.utf8)),
                                                    site: .web, pageURL: page)
        #expect(listed.entries.map(\.url) == [page, page], "downloaded from the page, not from the link the listing chose")
        #expect(listed.entries.map(\.pagePosition) == [1, 2])
        #expect(listed.entries.map(\.itemAddress.absoluteString) == ["https://www.w3schools.com/html/mov_bbb.mp4",
                                                                     "https://www.w3schools.com/html/movie.mp4"],
                "each is saved under the link to its file")

        // No usable link of their own: the page's address, told apart by position.
        let shared = """
        {"_type":"playlist","id":"p","title":"Clips","entries":[
         {"_type":"url","id":"a","title":"First","webpage_url":"https://www.w3schools.com/html/html5_video.asp#top","url":"clip-a"},
         {"_type":"url","id":"b","title":"Second","webpage_url":"https://www.w3schools.com/html/html5_video.asp","url":"clip-b"}
        ]}
        """
        let byPosition = SiteMediaResolver.playlistInfo(try JSONDecoder().decode(YtDlpInfo.self, from: Data(shared.utf8)),
                                                        site: .web, pageURL: page)
        #expect(byPosition.entries.map(\.url) == [page, page])
        #expect(byPosition.entries.map(\.pagePosition) == [1, 2])
        #expect(byPosition.entries.map(\.itemAddress.absoluteString) == [page.absoluteString + "#item-1", page.absoluteString + "#item-2"])

        // The same media link twice (w3schools really shows one file in two players): from the page, by position.
        let repeated = """
        {"_type":"playlist","id":"r","title":"HTML Video","entries":[
         {"_type":"url","id":"1","title":"HTML Video (1)","webpage_url":"https://www.w3schools.com/html/html5_video.asp","url":"https://www.w3schools.com/html/mov_bbb.mp4"},
         {"_type":"url","id":"2","title":"HTML Video (2)","webpage_url":"https://www.w3schools.com/html/html5_video.asp","url":"https://www.w3schools.com/html/mov_bbb.mp4"}
        ]}
        """
        let twice = SiteMediaResolver.playlistInfo(try JSONDecoder().decode(YtDlpInfo.self, from: Data(repeated.utf8)),
                                                   site: .web, pageURL: page)
        #expect(twice.entries.map(\.url) == [page, page])
        #expect(twice.entries.map(\.pagePosition) == [1, 2])
        #expect(twice.entries.map(\.itemAddress.absoluteString) == [page.absoluteString + "#item-1", page.absoluteString + "#item-2"],
                "a link both share doesn't tell them apart, so the second isn't taken for a duplicate of the first")

        // The position reaches the engine.
        var variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: page, outputExtension: "mp4", label: "Best",
                                   pageURL: page, formatSelector: "bv+ba/b/bv", playlistIndex: 2)
        variant.mergeFormat = "mp4"
        let args = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: variant,
                                                               workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        let i = try #require(args.firstIndex(of: "--playlist-items"))
        #expect(args[i + 1] == "2")
    }

    // MARK: Which videos are fetched by their position on a page

    static let youtubeList = URL(string: "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")!

    /// A YouTube playlist that holds the same video twice (YouTube and YouTube Music allow it).
    static let repeatedYouTube = """
    {"_type":"playlist","id":"PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf","title":"Mix","entries":[
     {"_type":"url","ie_key":"Youtube","id":"jNQXAC9IVRw","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Me at the zoo"},
     {"_type":"url","ie_key":"Youtube","id":"dQw4w9WgXcQ","url":"https://www.youtube.com/watch?v=dQw4w9WgXcQ","title":"Other"},
     {"_type":"url","ie_key":"Youtube","id":"jNQXAC9IVRw","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Me at the zoo (again)"}
    ]}
    """

    static func listing(_ json: String, site: SiteKind = .web, page: URL) throws -> SitePlaylistInfo {
        SiteMediaResolver.playlistInfo(try JSONDecoder().decode(YtDlpInfo.self, from: Data(json.utf8)), site: site, pageURL: page)
    }

    static func resolver(_ engine: FakeEngine) -> SiteMediaResolver {
        SiteMediaResolver(toolchains: FixedToolchain(value: engine.toolchain),
                          temporaryRoot: engine.root.appendingPathComponent("Temp", isDirectory: true),
                          termination: ChildTerminationPolicy(interruptGrace: 0.5, terminateGrace: 0.5))
    }

    /// The download the playlist chooser makes of an entry for "Video, up to 1080p" in compatible MP4
    /// (MediaSheetViewModel.playlistVariant and makePlaylistRequests, copied: NexusUI isn't a dependency here).
    static func chooserItem(_ entry: SitePlaylistEntry) throws -> DownloadItem {
        let variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: entry.url, height: 1080, outputExtension: "mp4",
                                   label: "Up to 1080p", pageURL: entry.url, formatSelector: "bv+ba/b/bv",
                                   fallbackSelector: "bv+ba/b/bv", mux: .ffmpeg, audioOnly: false, mergeFormat: "mp4",
                                   playlistIndex: entry.pagePosition, remuxVideo: "mp4",
                                   formatSort: "res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a")
        return DownloadItem(kind: .site, source: .media, url: entry.itemAddress, fileName: "\(entry.index).mp4",
                            destinationDirectory: "/tmp",
                            mediaVariantJSON: String(decoding: try JSONEncoder().encode(variant), as: UTF8.self))
    }

    /// Runs the real download handler against the fake engine; returns the error's message, if any.
    static func download(_ item: DownloadItem, engine: FakeEngine, name: String) async -> String? {
        let toolchain = SiteToolchain(ytDlp: engine.executable, ytDlpVersion: "2026.10.26", channel: .stable,
                                      ffmpegDirectory: engine.binDirectory, runtimeDirectory: engine.runtime)
        let handler = SiteMediaDownloadHandler(toolchains: FixedToolchain(value: toolchain), muxer: nil,
                                               termination: ChildTerminationPolicy(interruptGrace: 1, terminateGrace: 0.5))
        let work = engine.root.appendingPathComponent("Temp/media-\(name)", isDirectory: true)
        let out = engine.root.appendingPathComponent("Downloads/\(name).mp4.nexuspartial")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try await handler.download(item: item, headers: [], cookies: nil, workingDirectory: work, outputURL: out) { _, _ in }
            return nil
        } catch {
            return (error as? NexusError)?.errorDescription ?? "\(error)"
        }
    }

    @Test("A YouTube or Dailymotion playlist that lists one video twice is unchanged: each copy keeps the video's page, no positions")
    func repeatedVideoKeepsItsPage() throws {
        let dailymotion = """
        {"_type":"playlist","id":"x6hynp","title":"Clips","entries":[
         {"_type":"url","ie_key":"Dailymotion","id":"x5kesuj","url":"https://www.dailymotion.com/video/x5kesuj","title":"A"},
         {"_type":"url","ie_key":"Dailymotion","id":"x8abcd1","url":"https://www.dailymotion.com/video/x8abcd1","title":"B"},
         {"_type":"url","ie_key":"Dailymotion","id":"x5kesuj","url":"https://www.dailymotion.com/video/x5kesuj","title":"A again"}
        ]}
        """
        let cases: [(site: SiteKind, list: URL, json: String, pages: [String])] = [
            (.youtube, Self.youtubeList, Self.repeatedYouTube,
             ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
              "https://www.youtube.com/watch?v=jNQXAC9IVRw"]),
            (.dailymotion, URL(string: "https://www.dailymotion.com/playlist/x6hynp")!, dailymotion,
             ["https://www.dailymotion.com/video/x5kesuj", "https://www.dailymotion.com/video/x8abcd1",
              "https://www.dailymotion.com/video/x5kesuj"]),
        ]
        for c in cases {
            let info = try Self.listing(c.json, site: c.site, page: c.list)
            #expect(info.entries.map(\.index) == [1, 2, 3])
            #expect(info.entries.map(\.pagePosition) == [nil, nil, nil], "\(c.site): a playlist's videos have pages of their own")
            #expect(info.entries.map(\.url.absoluteString) == c.pages, "\(c.site)")
            #expect(info.entries.map(\.itemAddress) == info.entries.map(\.url),
                    "\(c.site): saved under the video's page, so the second copy is skipped as a duplicate, as before")
            #expect(info.entries.allSatisfy { SitePageClassifier.classify($0.url)?.site == c.site }, "the download handler accepts each one")
        }
    }

    @Test("End to end: every copy of a video a YouTube playlist lists twice downloads from the video's own page")
    func repeatedVideoDownloads() async throws {
        let engine = try FakeEngine()
        try engine.write("info.json", Self.repeatedYouTube)
        let list = try await Self.resolver(engine).resolvePlaylist(pageURL: Self.youtubeList)
        #expect(list.entries.count == 3)
        try engine.prepareDownload([("137", "mp4", Data("video".utf8))])
        var failures: [String] = []
        for entry in list.entries {
            let item = try Self.chooserItem(entry)
            if let failure = await Self.download(item, engine: engine, name: "\(entry.index)") {
                failures.append("entry \(entry.index) saved as \(item.url.absoluteString): \(failure)")
            }
        }
        #expect(failures.isEmpty, "\(failures)")
        let downloads = engine.argvRuns().filter { !$0.contains("-J") }
        #expect(downloads.compactMap(\.last).sorted() == ["https://www.youtube.com/watch?v=dQw4w9WgXcQ",
                                                          "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                                                          "https://www.youtube.com/watch?v=jNQXAC9IVRw"])
        #expect(downloads.allSatisfy { !$0.contains("--playlist-items") }, "a video with its own page needs no position")
    }

    @Test("Positions are the site engine's: a place it lists as empty (null) still counts")
    func emptyPlacesKeepPositions() throws {
        let page = URL(string: "https://www.example.com/clips")!
        let json = """
        {"_type":"playlist","id":"clips","title":"Clips","entries":[
         null,
         {"id":"a","title":"First","webpage_url":"https://www.example.com/clips"},
         null,
         {"id":"b","title":"Second","webpage_url":"https://www.example.com/clips"}
        ]}
        """
        let info = try Self.listing(json, page: page)
        #expect(info.entries.map(\.title) == ["First", "Second"])
        #expect(info.entries.map(\.index) == [2, 4])
        #expect(info.entries.map(\.pagePosition) == [2, 4], "--playlist-items 1 would be the empty place, 2 is \"First\"")
        #expect(info.skippedCount == 2, "the empty places are counted as left out")
    }

    @Test("End to end: a video whose listed link is a stream (.m3u8, .mpd) or a signed link is downloaded from the page by its position")
    func streamsComeFromThePage() async throws {
        let page = URL(string: "https://news.example.com/story")!
        let engine = try FakeEngine()
        try engine.write("info.json", """
        {"_type":"playlist","id":"story","title":"Story","entries":[
         {"id":"story-1","title":"HLS player","webpage_url":"https://news.example.com/story","url":"https://cdn.example.com/hls/clip/720p.m3u8"},
         {"id":"story-2","title":"DASH player","webpage_url":"https://news.example.com/story","url":"https://cdn.example.com/dash/clip.mpd"},
         {"id":"story-3","title":"Signed file","webpage_url":"https://news.example.com/story","url":"https://cdn.example.com/v/clip.mp4?token=abc&expires=1764400000"}
        ]}
        """)
        let info = try await Self.resolver(engine).resolve(pageURL: page, cookieHeader: nil, userAgent: nil)
        let list = try #require(info.playlist, "the page holds several videos")
        #expect(list.entries.map(\.url) == [page, page, page], "never the listing's link, which expires and fixes one quality")
        #expect(list.entries.map(\.pagePosition) == [1, 2, 3])
        #expect(list.entries.map(\.itemAddress.absoluteString) == (1...3).map { page.absoluteString + "#item-\($0)" },
                "a stream's or signed link changes from one listing to the next, so it doesn't name the video")
        try engine.prepareDownload([("hls-720", "mp4", Data("video".utf8))])
        let failure = await Self.download(try Self.chooserItem(list.entries[0]), engine: engine, name: "stream")
        #expect(failure == nil)
        let argv = try #require(engine.argvRuns().last(where: { !$0.contains("-J") }))
        #expect(argv.last == page.absoluteString, "the engine gets the page itself")
        let i = try #require(argv.firstIndex(of: "--playlist-items"))
        #expect(argv[i + 1] == "1")
        #expect(!argv.contains { $0.contains("cdn.example.com") })
    }

    @Test("A video that would need a position past what the engine takes (1,000) is counted as left out, not offered")
    func positionsUpToTheEngineLimit() throws {
        let page = URL(string: "https://www.example.com/wall")!
        let shared = (1...1001).map { #"{"id":"v\#($0)","title":"Clip \#($0)","webpage_url":"https://www.example.com/wall"}"# }
        let own = #"{"_type":"url","ie_key":"Youtube","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Own page"}"#
        let json = #"{"_type":"playlist","id":"wall","title":"Wall","entries":["# + (shared + [own]).joined(separator: ",") + "]}"
        let info = try Self.listing(json, page: page)
        #expect(info.entries.count == 1001)
        #expect(info.skippedCount == 1, "clip 1,001")
        let highest = try #require(info.entries.compactMap(\.pagePosition).max())
        #expect(highest == YtDlpArgumentBuilder.maxPlaylistItems)
        let variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: page, outputExtension: "mp4", label: "Best",
                                   pageURL: page, formatSelector: "bv+ba/b/bv", playlistIndex: highest)
        #expect(throws: Never.self, "every position offered is one the engine takes") {
            _ = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: variant,
                                                           workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        }
        let last = try #require(info.entries.last)
        #expect(last.index == 1002 && last.pagePosition == nil, "a video with a page of its own needs no position")
    }

    @Test("A mixed page: players from other sites keep their page (twice is still a duplicate); the page's own videos get the engine's positions")
    func mixedPage() throws {
        let page = URL(string: "https://blog.example.com/post")!
        let json = """
        {"_type":"playlist","id":"post","title":"Post","entries":[
         {"_type":"url","ie_key":"Youtube","url":"https://www.youtube.com/embed/jNQXAC9IVRw","title":"Embedded"},
         {"id":"post-2","title":"[Deleted video]","webpage_url":"https://blog.example.com/post"},
         {"id":"post-3","title":"Bad","url":"javascript:alert(1)"},
         {"id":"post-4","title":"Own file","webpage_url":"https://blog.example.com/post","url":"https://cdn.example.com/a.mp4"},
         {"id":"post-5","title":"HLS player","webpage_url":"https://blog.example.com/post"},
         {"id":"post-6","title":"Another","webpage_url":"https://blog.example.com/post#player"},
         {"_type":"url","ie_key":"Youtube","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Embedded again"}
        ]}
        """
        let info = try Self.listing(json, page: page)
        let zoo = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        #expect(info.entries.map(\.index) == [1, 4, 5, 6, 7])
        #expect(info.entries.map(\.url.absoluteString) == [zoo, page.absoluteString, page.absoluteString, page.absoluteString, zoo])
        #expect(info.entries.map(\.pagePosition) == [nil, 4, 5, 6, nil])
        #expect(info.entries.map(\.itemAddress.absoluteString) == [zoo, "https://cdn.example.com/a.mp4", page.absoluteString + "#item-5",
                                                                   page.absoluteString + "#item-6", zoo])
        #expect(info.skippedCount == 2)
    }

    @Test("A page whose only video has no page of its own opens the chooser for it (by position), without a second engine run")
    func onlyVideoByPosition() async throws {
        let engine = try FakeEngine()
        try engine.write("info.json", """
        {"_type":"playlist","id":"clip","title":"Clip page","entries":[
         {"id":"clip-1","title":"The clip","webpage_url":"https://www.example.com/clip","url":"https://cdn.example.com/clip.mp4"}
        ]}
        """)
        let info = try await Self.resolver(engine).resolve(pageURL: URL(string: "https://www.example.com/clip")!,
                                                           cookieHeader: nil, userAgent: nil)
        let list = try #require(info.playlist)
        #expect(list.entries.map(\.pagePosition) == [1])
        #expect(list.entries.map(\.url.absoluteString) == ["https://www.example.com/clip"])
        #expect(list.entries.map(\.itemAddress.absoluteString) == ["https://cdn.example.com/clip.mp4"])
        #expect(engine.argvRuns().count == 1)
    }
}
