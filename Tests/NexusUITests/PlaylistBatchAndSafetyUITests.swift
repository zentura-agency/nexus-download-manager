import Foundation
import Testing
import NexusCore
@testable import NexusUI

/// A site engine that lists playlists (and otherwise behaves like ``FakeSiteResolver``).
final class FakePlaylistResolver: SiteMediaResolving, @unchecked Sendable {
    private let lock = NSLock()
    var info: SiteMediaInfo?
    var playlist: SitePlaylistInfo?
    private(set) var playlistCalls: [URL] = []
    init(info: SiteMediaInfo? = nil, playlist: SitePlaylistInfo? = nil) { self.info = info; self.playlist = playlist }
    func resolve(pageURL: URL, cookieHeader: String?, userAgent: String?) async throws -> SiteMediaInfo {
        guard let info = lock.withLock({ info }) else { throw NexusError.siteMedia(.unsupported, "Nexus can't find a video at this address.") }
        return info
    }
    func resolvePlaylist(pageURL: URL) async throws -> SitePlaylistInfo {
        let p = lock.withLock { () -> SitePlaylistInfo? in playlistCalls.append(pageURL); return playlist }
        guard let p else { throw NexusError.siteMedia(.noVideo, "This playlist has no videos Nexus can download.") }
        return p
    }
}

final class FakeLinkGrabber: PageLinkGrabbing, @unchecked Sendable {
    let links: [URL]
    init(_ links: [URL]) { self.links = links }
    func fileLinks(onPage url: URL) async throws -> (pageURL: URL, links: [URL]) { (url, links) }
}

final class FakeSafetyChecker: FileSafetyChecking, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var checked: [URL] = []
    func check(fileAt url: URL, kind: FileRiskKind) async -> FileSafetyReport {
        lock.withLock { checked.append(url) }
        return FileSafetyReport(verdict: .unsigned, summary: "Not signed: macOS will block it.", checkedWith: ["Gatekeeper"])
    }
}

enum PlaylistFixtures {
    static let listURL = URL(string: "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")!
    static let playlist = SitePlaylistInfo(
        site: .youtube, pageURL: listURL, title: "Talks / 2026", uploader: "TED",
        entries: (1...12).map { SitePlaylistEntry(index: $0, url: URL(string: "https://www.youtube.com/watch?v=vid\(String(format: "%08d", $0))")!,
                                                  title: $0 == 3 ? "Talk: three?" : "Talk \($0)", durationSeconds: Double($0 * 60)) },
        totalCount: 14, skippedCount: 2)
}

@Suite("Playlists, several files and download safety", .serialized)
@MainActor
struct PlaylistBatchAndSafetyUITests {
    @Test("A playlist address lists its videos; the chosen ones become site downloads in a folder named after the playlist")
    func playlistFlow() async throws {
        let resolver = FakePlaylistResolver(playlist: PlaylistFixtures.playlist)
        let env = TestEnvironment.make(siteMedia: resolver, siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: PlaylistFixtures.listURL, kind: .sitePage,
                                                                             pageURL: PlaylistFixtures.listURL))
        #expect(vm.isPlaylistAddress)
        await vm.load()
        let info = try #require(vm.playlistInfo)
        #expect(info.entries.count == 12)
        #expect(vm.selectedPlaylistEntries.count == 12, "everything is selected at first")
        #expect(vm.heading == "Talks / 2026")
        vm.playlistFilter = "talk 1"
        #expect(vm.visiblePlaylistEntries.map(\.index) == [1, 10, 11, 12])
        vm.selectAllVisible(false)
        #expect(vm.selectedPlaylistEntries.count == 8)
        vm.playlistFilter = ""
        vm.playlistMode = .video
        vm.playlistQuality = .p720
        #expect(await vm.downloadPlaylist())
        let requests = await env.downloads.addedRequests
        #expect(requests.count == 8)
        let third = try #require(requests.first { $0.url.absoluteString.hasSuffix("vid00000003") })
        #expect(third.kind == .site)
        #expect(third.fileName == "03 - Talk_ three_.mp4" || third.fileName?.hasPrefix("03 - Talk") == true)
        #expect(third.allowDuplicate == false, "a playlist added twice doesn't make duplicates")
        #expect(third.destinationDirectory?.hasSuffix("/Videos/Talks _ 2026") == true || third.destinationDirectory?.contains("Talks") == true)
        let variant = try JSONDecoder().decode(MediaVariant.self, from: Data(try #require(third.mediaVariantJSON).utf8))
        #expect(variant.formatSort == "res:720,vcodec:h264,acodec:aac,ext:mp4:m4a")
        #expect(variant.remuxVideo == "mp4" && variant.mergeFormat == "mp4" && variant.outputExtension == "mp4")
        #expect(variant.formatSelector == "bv+ba/b/bv")
    }

    @Test("Videos without a page of their own download from the page by position, each saved under an address of its own")
    func itemsByPosition() async throws {
        let pageURL = URL(string: "https://www.w3schools.com/html/html5_video.asp")!
        let file = URL(string: "https://www.w3schools.com/html/mov_horse.mp4")!
        // As the site engine lists them: the first two players show the same file, the third a file of its own.
        let list = SitePlaylistInfo(site: .web, pageURL: pageURL, title: "HTML Video", entries: [
            SitePlaylistEntry(index: 1, url: pageURL, title: "HTML Video (1)", pagePosition: 1),
            SitePlaylistEntry(index: 2, url: pageURL, title: "HTML Video (2)", pagePosition: 2),
            SitePlaylistEntry(index: 3, url: pageURL, title: "Horse", pagePosition: 3, directURL: file),
        ])
        var page = SiteMediaInfo(site: .web, pageURL: pageURL, title: "HTML Video")
        page.playlist = list
        let env = TestEnvironment.make(siteMedia: FakePlaylistResolver(info: page, playlist: list), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: pageURL, kind: .sitePage, pageURL: pageURL))
        await vm.load()
        #expect(vm.selectedPlaylistEntries.count == 3)
        #expect(await vm.downloadPlaylist())
        let requests = await env.downloads.addedRequests
        #expect(requests.map(\.url.absoluteString).sorted()
                    == [pageURL.absoluteString + "#item-1", pageURL.absoluteString + "#item-2", file.absoluteString].sorted(),
                "three addresses, so none is taken for a duplicate of another")
        let variants = try requests.map { try JSONDecoder().decode(MediaVariant.self, from: Data(try #require($0.mediaVariantJSON).utf8)) }
        #expect(Set(variants.compactMap(\.playlistIndex)) == [1, 2, 3])
        #expect(variants.allSatisfy { $0.pageURL == pageURL }, "the engine gets the page itself, also for the video whose file link is known")
        // A video with an address of its own is saved under it, unchanged.
        let own = SitePlaylistEntry(index: 3, url: URL(string: "https://www.w3schools.com/html/movie.mp4")!, title: "Bear")
        #expect(own.itemAddress == own.url)
    }

    @Test("Audio from a playlist: MP3 or M4A, numbered names, Music")
    func playlistAudio() {
        let audio = MediaSheetViewModel.playlistVariant(entryURL: PlaylistFixtures.listURL, mode: .audio, maxHeight: nil,
                                                        audioFormat: .mp3, preferMP4: true)
        #expect(audio.audioConvert == "mp3" && audio.outputExtension == "mp3" && audio.formatSelector == "ba/b")
        #expect(audio.formatSort == nil && audio.remuxVideo == nil)
        let entry = SitePlaylistEntry(index: 7, url: PlaylistFixtures.listURL, title: "Song")
        #expect(MediaSheetViewModel.playlistFileName(entry: entry, count: 120, ext: "mp3") == "007 - Song.mp3")
        #expect(MediaSheetViewModel.playlistFileName(entry: entry, count: 9, ext: "m4a") == "07 - Song.m4a")
        let best = MediaSheetViewModel.playlistVariant(entryURL: PlaylistFixtures.listURL, mode: .video, maxHeight: nil,
                                                       audioFormat: .m4a, preferMP4: false)
        #expect(best.formatSort == nil && best.mergeFormat == "mkv" && best.outputExtension == "mkv")
    }

    @Test("A page with several videos (any site) switches to the chooser; a post's \"Choose from all items\" too")
    func pageWithSeveralVideos() async throws {
        var page = SiteMediaInfo(site: .web, pageURL: URL(string: "https://www.ted.com/playlists/1")!, title: "TED list")
        page.playlist = PlaylistFixtures.playlist
        let env = TestEnvironment.make(siteMedia: FakePlaylistResolver(info: page, playlist: PlaylistFixtures.playlist),
                                       siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: page.pageURL, kind: .sitePage, pageURL: page.pageURL))
        #expect(vm.heading == "Video on ted.com")
        await vm.load()
        #expect(vm.playlistInfo?.entries.count == 12)
    }

    @Test("⌘N: a playlist address (or \"whole playlist\") and \"Find Videos on This Page\" hand over to the picker")
    func newDownloadHandOffs() async throws {
        let env = TestEnvironment.make(siteMedia: FakePlaylistResolver(), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let list = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: PlaylistFixtures.listURL.absoluteString + "&si=abc"))
        #expect(list.problems.isEmpty, "a playlist is not \"not a single video\"")
        #expect(await list.submit())
        #expect(list.pendingSiteURL == PlaylistFixtures.listURL)
        let both = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"))
        #expect(await both.submit())
        #expect(both.pendingSiteURL?.absoluteString == "https://www.youtube.com/watch?v=jNQXAC9IVRw", "the video by default")
        let whole = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"))
        whole.wholePlaylist = true
        #expect(await whole.submit())
        #expect(whole.pendingSiteURL == PlaylistFixtures.listURL)
        let page = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.ted.com/talks/some_talk"))
        #expect(page.webPage != nil)
        #expect(page.findVideosOnPage())
        #expect(page.pendingSiteURL?.absoluteString == "https://www.ted.com/talks/some_talk")
        #expect(await env.downloads.addedRequests.isEmpty)
    }

    @Test("⌘N: a playlist or channel address is read by the site engine like a video page; only a file is probed")
    func playlistAddressForm() async throws {
        let env = TestEnvironment.make(siteMedia: FakePlaylistResolver(), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let channel = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.youtube.com/@NASA/shorts"))
        #expect(channel.sitePage == nil && channel.sitePlaylist != nil)
        // The form adapts as it does for a video page: no Probe, no file name, no connections.
        #expect(channel.opensSitePicker)
        #expect(!channel.canProbe)
        #expect(channel.probeHelp == "Playlists are read by the site engine: Download lists their videos")
        #expect(channel.fileNameNote == "Named after each video")
        #expect(channel.automaticCategoryLabel == "Automatic (Videos or Music)")
        await channel.probe()
        #expect(channel.probeState == .idle, "Probe would only fetch the channel page's HTML")
        #expect(await env.downloads.calls.contains("probe") == false)
        // Download still opens the chooser with the form's choices.
        #expect(await channel.submit())
        #expect(channel.pendingSiteURL?.absoluteString == "https://www.youtube.com/@NASA/shorts")
        #expect(channel.pendingSiteOptions != nil)
        #expect(await env.downloads.addedRequests.isEmpty)

        let video = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.youtube.com/watch?v=jNQXAC9IVRw"))
        #expect(video.opensSitePicker && !video.canProbe)
        #expect(video.fileNameNote == "Named after the video")
        #expect(video.probeHelp == "Video pages are read by the site engine: Download shows the qualities and sizes")
        #expect(video.automaticCategoryLabel == "Automatic (Videos or Music)")

        // A watch link that also names a playlist is a video page until "whole playlist" is chosen.
        let both = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(
            url: "https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"))
        #expect(both.sitePage != nil && both.sitePlaylist != nil)
        #expect(both.opensSitePicker && !both.canProbe)
        #expect(both.fileNameNote == "Named after the video")
        #expect(both.probeHelp == video.probeHelp)
        both.wholePlaylist = true
        #expect(both.opensSitePicker && !both.canProbe)
        #expect(both.fileNameNote == "Named after each video")
        #expect(both.probeHelp == channel.probeHelp)
        #expect(await both.submit())
        #expect(both.pendingSiteURL == PlaylistFixtures.listURL)

        let file = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://example.com/file.zip"))
        #expect(!file.opensSitePicker && file.canProbe)
        #expect(file.fileNameNote == nil)
        #expect(file.fileName == "file.zip")
        #expect(file.probeHelp == "Ask the server for the size, file name and resume support")
        #expect(file.automaticCategoryLabel == "Automatic (Archives)")
        await file.probe()
        #expect(await env.downloads.calls.contains("probe"))
        #expect(file.probeState != .idle)
    }

    @Test("⌘N: \"Find Videos on This Page\" is offered for pages on any site and for stream playlists, never for a link to a file")
    func findVideosOnlyForPages() async throws {
        let env = TestEnvironment.make(siteMedia: FakePlaylistResolver(), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        for file in ["http://127.0.0.1:8766/files/Setup.dmg", "https://mirror.example.net/pub/tool.zip",
                     "https://cdn.example.com/media/Talk.MP4?token=abc", "https://example.com/dl/Installer.exe",
                     "https://example.com/src/nexus-1.0.tar.gz", "https://example.com/docs/report.pdf",
                     "https://example.com/music/song.flac", "https://example.com/photos/IMG_0001.JPG",
                     "https://releases.example.org/ubuntu-26.04-desktop-amd64.iso", "https://example.com/t/linux.torrent"] {
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: file))
            #expect(vm.webPage == nil, "\(file) is a file: Download saves it")
            #expect(!vm.findVideosOnPage())
            #expect(vm.pendingSiteURL == nil)
        }
        for page in ["https://example.com/", "https://www.ted.com/talks/some_talk", "https://news.example.org/story?id=7",
                     "https://example.com/watch.php?v=1"] {
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: page))
            #expect(vm.webPage != nil, "\(page) is a page the site engine can read")
        }
        // A stream playlist: Download saves only its short text, while the site engine fetches the video.
        for stream in ["https://cdn.example.com/live/master.m3u8", "https://cdn.example.com/dash/manifest.mpd",
                       "https://cdn.example.com/hds/manifest.f4m", "https://media.example.com/vod/video.ism"] {
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: stream))
            #expect(vm.webPage != nil, "\(stream): no Find Videos on This Page")
            #expect(vm.findVideosOnPage())
            #expect(vm.pendingSiteURL?.absoluteString == stream)
        }
        // A page whose name has a dot is still a page, unless it ends in a type of file people download.
        for page in ["https://archive.org/details/gd1977-05-08.sbd.hicks.4982.sbeok.shnf",
                     "https://g1.globo.com/politica/noticia/2026/11/29/titulo-da-noticia.ghtml",
                     "https://news.example.com/article.v2", "https://news.example.com/2026.11.29-news",
                     "https://www.bbc.co.uk/news/1234567.stm", "https://www.ted.com/talks/v2.1",
                     "https://en.wikipedia.org/wiki/Node.js", "https://en.wikipedia.org/wiki/Amazon.com"] {
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: page))
            #expect(vm.webPage != nil, "\(page) is a page the site engine can read")
        }
        #expect(await env.downloads.addedRequests.isEmpty)
    }

    @Test("Batch: a folder page's files are listed, picked by type, and saved in a folder named after the page")
    func folderPage() async throws {
        let base = "https://files.example.net/TV/Show/Season%2001/"
        let links = ["E01.mp4", "E01.srt", "E02.mp4", "E02.srt", "E03.mp4"].map { URL(string: base + $0)! }
        let env = TestEnvironment.make(linkGrabber: FakeLinkGrabber(links))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = BatchAddViewModel(model: model, text: base)
        #expect(vm.singlePage?.absoluteString == base)
        await vm.grabLinks()
        #expect(vm.grabState == .done(5))
        #expect(vm.preview.urls.count == 5)
        #expect(vm.subfolderName == "Season 01")
        #expect(vm.typeCounts.map(\.ext) == ["mp4", "srt"])
        vm.setType("srt", selected: false)
        #expect(vm.selectedURLs.count == 3)
        vm.toggle(links[4])
        #expect(vm.selectedURLs.map(\.lastPathComponent) == ["E01.mp4", "E02.mp4"])
        #expect(await vm.submit())
        let requests = await env.downloads.addedRequests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.destinationDirectory?.hasSuffix("/Season 01") == true })
        #expect(requests.first?.referrer?.absoluteString == base)
    }

    @Test("A program from a site the user hasn't used asks first; Trust removes the warning")
    func safetyConfirmation() async throws {
        let env = TestEnvironment.make()
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://download.free-tools.xyz/Installer.dmg"))
        #expect(vm.safety.level == .warning)
        #expect(await vm.submit() == false)
        #expect(vm.askRiskConfirmation)
        #expect(await env.downloads.addedRequests.isEmpty)
        vm.riskConfirmed = true
        #expect(await vm.submit())
        #expect(await env.downloads.addedRequests.count == 1)
        await vm.trustSite("free-tools.xyz")
        #expect(model.settings.privacy.trustedSites.contains("free-tools.xyz"))
        let again = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://download.free-tools.xyz/Other.pkg"))
        #expect(again.safety.level == .none)
        // Media from anywhere is never questioned; video site pages aren't either.
        #expect(AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "http://203.0.113.9/movie.mp4")).safety.level == .none)
        #expect(AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://youtu.be/jNQXAC9IVRw")).safety.level == .none)
    }

    @Test("A completed program is checked; an unsigned one gets a report the Details panel shows")
    func postDownloadCheck() async throws {
        let checker = FakeSafetyChecker()
        let env = TestEnvironment.make(safetyChecker: checker)
        let model = await env.startedModel()
        defer { model.stop() }
        let item = DownloadItem(url: URL(string: "https://download.free-tools.xyz/Installer.dmg")!, fileName: "Installer.dmg",
                                destinationDirectory: "/tmp", status: .completed)
        model.checkCompletedDownload(item)
        for _ in 0..<100 where model.safetyReports.report(for: item.id) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.safetyReports.report(for: item.id)?.verdict == .unsigned)
        #expect(checker.checked.first?.lastPathComponent == "Installer.dmg")
        // Media isn't checked.
        let movie = DownloadItem(url: URL(string: "https://e.com/m.mp4")!, fileName: "m.mp4", destinationDirectory: "/tmp", status: .completed)
        model.checkCompletedDownload(movie)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.safetyReports.report(for: movie.id) == nil)
    }
}
