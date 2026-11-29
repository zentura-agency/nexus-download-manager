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

    @Test("Several videos on one page: each keeps its own media link, or else its position on the page")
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
        #expect(listed.entries.map(\.url.absoluteString) == ["https://www.w3schools.com/html/mov_bbb.mp4",
                                                             "https://www.w3schools.com/html/movie.mp4"])
        #expect(listed.entries.allSatisfy { $0.pagePosition == nil })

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

        // The position reaches the engine.
        var variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: page, outputExtension: "mp4", label: "Best",
                                   pageURL: page, formatSelector: "bv+ba/b/bv", playlistIndex: 2)
        variant.mergeFormat = "mp4"
        let args = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: variant,
                                                               workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        let i = try #require(args.firstIndex(of: "--playlist-items"))
        #expect(args[i + 1] == "2")
    }
}
