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
