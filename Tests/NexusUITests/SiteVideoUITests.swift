import Foundation
import Testing
import NexusCore
@testable import NexusUI

/// Fake site engine: returns `info` (or throws `error`) and records what it was given.
final class FakeSiteResolver: SiteMediaResolving, @unchecked Sendable {
    private let lock = NSLock()
    var info: SiteMediaInfo?
    var error: NexusError?
    private(set) var calls: [(url: URL, cookie: String?, userAgent: String?)] = []
    init(info: SiteMediaInfo? = nil, error: NexusError? = nil) { self.info = info; self.error = error }
    func resolve(pageURL: URL, cookieHeader: String?, userAgent: String?) async throws -> SiteMediaInfo {
        let (e, i) = lock.withLock { () -> (NexusError?, SiteMediaInfo?) in
            calls.append((pageURL, cookieHeader, userAgent))
            return (error, info)
        }
        if let e { throw e }
        guard let i else { throw NexusError.siteMedia(.unknown, "no info") }
        return i
    }
}

final class FakeSiteTools: SiteToolStatusProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var ready: Bool
    /// Only yt-dlp is installed (an install that stopped part-way).
    private var partial: Bool
    private(set) var installed: Set<SiteTool> = []
    /// The first `rateLimitedAttempts` installs fail as GitHub's rate limit does.
    var rateLimitedAttempts = 0
    /// The first `failingAttempts` installs fail with a checksum error.
    var failingAttempts = 0
    private(set) var attempts = 0
    init(ready: Bool, partial: Bool = false) { self.ready = ready; self.partial = partial }
    func toolsStatus() async -> SiteToolsStatus {
        let (ready, partial) = lock.withLock { (self.ready, self.partial) }
        return SiteToolsStatus(tools: SiteTool.allCases.map { tool in
            let on = ready || (partial && tool == .ytDlp)
            return SiteToolStatus(tool: tool, isInstalled: on, version: on ? "1" : nil)
        })
    }
    func install(_ tools: Set<SiteTool>) async throws {
        let (limited, failing) = lock.withLock { () -> (Bool, Bool) in
            attempts += 1
            return (attempts <= rateLimitedAttempts, attempts <= failingAttempts)
        }
        if limited { throw NexusError.siteMedia(.rateLimited, "GitHub is limiting requests from this network right now.") }
        if failing { throw NexusError.siteMedia(.engineMissing, "The Deno download failed its checksum check.") }
        lock.withLock { installed = tools; ready = true }
    }
    func checkForUpdates() async throws -> Bool { false }
    func rollback(_ tool: SiteTool) async throws {}
    func remove(_ tool: SiteTool) async throws {}
}

enum SiteFixtures {
    static let page = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
    static func row(_ id: String, _ mode: SiteFormatRow.Mode, height: Int?, convert: String? = nil, available: Bool = true) -> SiteFormatRow {
        let v = MediaVariant(id: id, kind: .sitePage, url: page, outputExtension: mode == .audio ? (convert ?? "m4a") : "mp4",
                             label: id, pageURL: page, formatSelector: id, audioConvert: convert)
        var variant = v
        variant.height = height
        return SiteFormatRow(id: id, mode: mode, label: id, detail: "", height: height, isAvailable: available, variant: variant)
    }
    static let info = SiteMediaInfo(site: .youtube, pageURL: page, title: "Me at the zoo",
                                    videoRows: [row("v2160", .video, height: 2160, available: false), row("v1080", .video, height: 1080),
                                                row("v720", .video, height: 720), row("v360", .video, height: 360)],
                                    audioRows: [row("m4a", .audio, height: nil), row("mp3", .audio, height: nil, convert: "mp3")])
}

@Suite("Site video picker (pure helpers)")
struct SiteVideoPickerHelperTests {
    @Test func defaultRowsFollowThePreferences() {
        let video = SiteFixtures.info.videoRows, audio = SiteFixtures.info.audioRows
        #expect(MediaSheetViewModel.defaultSiteRow(video, mode: .video, maxHeight: 1080, audioFormat: .m4a) == "v1080")
        #expect(MediaSheetViewModel.defaultSiteRow(video, mode: .video, maxHeight: 480, audioFormat: .m4a) == "v360")
        #expect(MediaSheetViewModel.defaultSiteRow(video, mode: .video, maxHeight: nil, audioFormat: .m4a) == "v1080",
                "best available; the unavailable 2160p row (needs ffmpeg) is skipped")
        #expect(MediaSheetViewModel.defaultSiteRow(audio, mode: .audio, maxHeight: nil, audioFormat: .mp3) == "mp3")
        #expect(MediaSheetViewModel.defaultSiteRow(audio, mode: .audio, maxHeight: nil, audioFormat: .m4a) == "m4a")
    }

    @Test func detailsExplainWhySiteVideosHaveNoSegments() {
        #expect(DownloadDetailView.noSegmentsMessage(kind: .site, supportsRanges: nil).contains("site engine"))
        #expect(DownloadDetailView.noSegmentsMessage(kind: .hls, supportsRanges: nil).contains("playlist"))
        #expect(DownloadDetailView.noSegmentsMessage(kind: .http, supportsRanges: nil) == "Segment details appear once the download starts.")
        #expect(DownloadDetailView.noSegmentsMessage(kind: .http, supportsRanges: false).contains("doesn't support ranges"))
    }

    @Test func sessionIsOfferedOnlyForSignInStyleFailures() {
        for kind in [SiteFailureKind.loginRequired, .botCheck, .noAccess] { #expect(MediaSheetViewModel.sessionHelps(kind)) }
        for kind in [SiteFailureKind.drm, .geo, .unsupported, .siteChanged, .network, .rateLimited] { #expect(!MediaSheetViewModel.sessionHelps(kind)) }
    }

    @Test func fileNamesCarryResolutionOnlyForVideo() {
        #expect(MediaSheetViewModel.siteFileName(title: "Me at the zoo", row: SiteFixtures.row("v720", .video, height: 720)) == "Me at the zoo [720p].mp4")
        #expect(MediaSheetViewModel.siteFileName(title: "Me at the zoo", row: SiteFixtures.row("mp3", .audio, height: nil, convert: "mp3")) == "Me at the zoo.mp3")
    }

    /// The first-use notice (also shown in Settings → Site Video) is what the user agrees to before
    /// anything is installed. A new named site must be added to it (and to README.md and the
    /// release notes template).
    @Test("The install notice names every named site, says other sites use the tools too, and keeps each license")
    @MainActor
    func installNoticeCoversEverySite() {
        let notice = MediaSheetViewModel.siteNotice
        // Only the sentence that lists the sites counts ("YouTube" also appears in Deno's description).
        let siteSentence = notice.components(separatedBy: ". ").first ?? ""
        let words = Set(siteSentence.components(separatedBy: CharacterSet.alphanumerics.inverted))
        for site in SiteKind.named {
            #expect(words.contains(site.displayName), "the install notice doesn't name \(site.displayName)")
        }
        #expect(siteSentence.contains("many other sites"), "pages on any other site (SiteKind.web) use the same tools")
        #expect(notice.contains("keeps them up to date"), "the tools update themselves (Settings > Site Video)")
        for (tool, license) in [("yt-dlp", "GPLv3+"), ("Deno", "MIT"), ("ffmpeg", "GPL")] {
            let details = notice.components(separatedBy: "\(tool) (").dropFirst().first?.prefix { $0 != ")" } ?? ""
            #expect(details.contains(license), "\(tool)'s license (\(license)) is missing from the install notice")
        }
        #expect(notice.contains("published checksums"))
        #expect(notice.contains("About 130 MB"))
    }
}

@Suite("Site video picker and routing", .serialized)
@MainActor
struct SiteVideoUITests {
    @Test("Without the tools the picker asks first; Install installs all three and then reads the page")
    func installFlow() async throws {
        let tools = FakeSiteTools(ready: false)
        let resolver = FakeSiteResolver(info: SiteFixtures.info)
        let env = TestEnvironment.make(siteMedia: resolver, siteTools: tools)
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        await vm.load()
        #expect(vm.state == .needsInstall)
        #expect(resolver.calls.isEmpty, "nothing runs before the user agrees")
        await vm.installSiteTools()
        #expect(tools.installed == [.ytDlp, .deno, .ffmpeg])
        #expect(vm.siteInfo != nil)
        #expect(vm.selectedSiteRow?.id == "v1080")
        #expect(model.settings.siteVideo.noticeAcknowledged)
    }

    @Test("GitHub rate limit: the picker waits and retries the full, verified install, then continues")
    func installWaitsForGitHub() async throws {
        let tools = FakeSiteTools(ready: false)
        tools.rateLimitedAttempts = 2
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: tools)
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage))
        vm.installRetryInterval = .milliseconds(50)
        await vm.load()
        vm.startInstall()
        var sawWaiting = false
        for _ in 0..<200 where vm.siteInfo == nil {
            if vm.isWaitingForGitHub { sawWaiting = true }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(sawWaiting, "the user is told it is waiting for GitHub")
        #expect(tools.attempts == 3)
        #expect(vm.siteInfo != nil, "after the limit, the page is read as usual")

        // Closing the pop-up stops the retries.
        let stuck = FakeSiteTools(ready: false)
        stuck.rateLimitedAttempts = 1000
        let env2 = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: stuck)
        let model2 = await env2.startedModel()
        defer { model2.stop() }
        let vm2 = MediaSheetViewModel(model: model2, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage))
        vm2.installRetryInterval = .milliseconds(20)
        vm2.startInstall()
        try await Task.sleep(for: .milliseconds(100))
        vm2.cancelInstall()
        let afterCancel = stuck.attempts
        try await Task.sleep(for: .milliseconds(150))
        #expect(stuck.attempts <= afterCancel + 1)
    }

    @Test("The session is not sent until the user asks; Retry uses it; the request carries it to the engine")
    func sessionOnlyAfterConsent() async throws {
        let resolver = FakeSiteResolver(error: .siteMedia(.loginRequired, "Instagram requires you to be signed in to view this."))
        let env = TestEnvironment.make(siteMedia: resolver, siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let page = URL(string: "https://www.instagram.com/reel/Chunk8-jurw/")!
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: page, kind: .sitePage, pageURL: page,
                                                                            cookieHeader: "sessionid=secret", userAgent: "UA"))
        await vm.load()
        #expect(resolver.calls.last?.cookie == nil, "first attempt without the session")
        #expect(vm.canRetryWithSession)
        resolver.error = nil
        resolver.info = SiteFixtures.info
        await vm.loadSite(useSession: true)
        #expect(resolver.calls.last?.cookie == "sessionid=secret")
        #expect(resolver.calls.last?.userAgent == "UA")
        #expect(await vm.download())
        let request = try #require(await env.downloads.addedRequests.last)
        #expect(request.kind == .site)
        #expect(request.cookies == "sessionid=secret")
        #expect(request.mediaVariantJSON?.contains("secret") == false)
    }

    @Test("With the session turned off, no retry is offered")
    func sessionOff() async throws {
        var settings = AppSettings.default
        settings.siteVideo.cookiesMode = .off
        let resolver = FakeSiteResolver(error: .siteMedia(.botCheck, "bot check"))
        let env = TestEnvironment.make(settings: settings, siteMedia: resolver, siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, cookieHeader: "SID=x"))
        await vm.load()
        #expect(!vm.canRetryWithSession)
    }

    @Test("DRM shows the protected state; audio-only downloads go to Music without a resolution in the name")
    func protectedAndAudio() async throws {
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(error: .protectedContent("drm")), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage))
        await vm.load()
        #expect(vm.state == .protected)

        let env2 = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: FakeSiteTools(ready: true))
        let model2 = await env2.startedModel()
        defer { model2.stop() }
        let vm2 = MediaSheetViewModel(model: model2, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage))
        await vm2.load()
        vm2.setSiteMode(.audio)
        #expect(vm2.selectedSiteRow?.id == "m4a")
        #expect(await vm2.download())
        let r = try #require(await env2.downloads.addedRequests.last)
        #expect(r.categoryID == CategoryClassifier.musicID)
        #expect(r.fileName == "Me at the zoo.m4a")
        #expect(r.url == SiteFixtures.page)
    }

    @Test("Opening or pasting a site page shows the picker; ⌘N skips the HTTP probe and hands over on Download")
    func routing() async throws {
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        model.presentAddDownload(url: URL(string: "https://youtu.be/jNQXAC9IVRw")!, referrer: nil, fileName: nil)
        guard case .media(let c)? = model.coordinator.sheet else { Issue.record("expected the picker, got \(String(describing: model.coordinator.sheet))"); return }
        #expect(c.kind == .sitePage)
        #expect(c.url.absoluteString.contains("jNQXAC9IVRw"))

        model.coordinator.dismissSheet()
        model.presentAddDownload(url: URL(string: "https://example.com/file.zip")!, referrer: nil, fileName: nil)
        guard case .addDownload? = model.coordinator.sheet else { Issue.record("expected the download form"); return }

        let form = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.dailymotion.com/video/x5kesuj"))
        #expect(form.sitePage?.site == .dailymotion)
        await form.probe()
        #expect(form.probeState == .idle, "no HTTP probe of the HTML page")
        #expect(await form.submit())
        #expect(form.pendingSitePage?.site == .dailymotion)
        #expect(await env.downloads.addedRequests.isEmpty, "nothing was added as a plain file")
    }
    @Test("An install that stopped after yt-dlp asks again and installs the rest before reading the page")
    func partialInstallAsksAgain() async throws {
        let tools = FakeSiteTools(ready: false, partial: true)
        let resolver = FakeSiteResolver(info: SiteFixtures.info)
        let env = TestEnvironment.make(siteMedia: resolver, siteTools: tools)
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        await vm.load()
        #expect(vm.state == .needsInstall, "yt-dlp alone isn't enough: Deno and ffmpeg are missing")
        #expect(resolver.calls.isEmpty)
        await vm.installSiteTools()
        #expect(tools.installed == [.ytDlp, .deno, .ffmpeg])
        #expect(vm.siteInfo != nil)
    }

    @Test("A failed install says so and offers Try Again, which runs the verified install again")
    func installFailureOffersTryAgain() async throws {
        let tools = FakeSiteTools(ready: false)
        tools.failingAttempts = 1
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: tools)
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        await vm.load()
        await vm.installSiteTools()
        guard case .installFailed(let message) = vm.state else {
            Issue.record("expected the install-failed state, got \(vm.state)")
            return
        }
        #expect(message.contains("checksum"))
        #expect(vm.isInstallFailed)
        await vm.installSiteTools()
        #expect(tools.attempts == 2)
        #expect(vm.siteInfo != nil)
    }

    @Test("The picker's heading is the video's title once read, never \"watch\" or the video id")
    func headingShowsTheVideoTitle() async throws {
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        #expect(vm.heading == "YouTube video")
        await vm.load()
        #expect(vm.heading == "Me at the zoo")
    }

    @Test("⌘N: an address without https:// opens the picker, the form's choices carry over, a channel page is explained")
    func newDownloadFormForSiteVideos() async throws {
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        let typed = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "youtu.be/jNQXAC9IVRw"))
        #expect(typed.sitePage?.site == .youtube)
        typed.destination = "/tmp/Chosen"
        typed.destinationEdited = true
        typed.priority = .high
        typed.speedLimitText = "500 KB"
        typed.startNow = false
        #expect(await typed.submit())
        #expect(await env.downloads.addedRequests.isEmpty, "never added as a plain download of the HTML page")
        let options = try #require(typed.pendingSiteOptions)
        #expect(options.destinationDirectory == "/tmp/Chosen")
        #expect(options.priority == .high)
        #expect(options.startImmediately == false)
        #expect(options.speedLimit == Formatting.parseByteCount("500 KB"))

        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage,
                                                                               pageURL: SiteFixtures.page, siteOptions: options))
        await vm.load()
        let request = try vm.makeSiteRequest(info: try #require(vm.siteInfo), row: try #require(vm.selectedSiteRow))
        #expect(request.destinationDirectory == "/tmp/Chosen")
        #expect(request.priority == .high)
        #expect(request.speedLimit == options.speedLimit)
        #expect(request.startImmediately == false)
        #expect(request.categoryID == CategoryClassifier.videosID)

        let channel = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://www.youtube.com/results?search_query=nasa"))
        #expect(channel.sitePage == nil)
        #expect(channel.problems.contains(AddDownloadViewModel.notASingleVideoMessage(.youtube)))
        #expect(!channel.canSubmit)
        #expect(await channel.submit() == false)
        #expect(await env.downloads.addedRequests.isEmpty)

        let word = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "asdf"))
        #expect(!word.problems.isEmpty)
        #expect(!word.canSubmit)
    }
    @Test("A page without sound opens on Video even when the default mode is Audio")
    func silentPageFallsBackToVideo() async throws {
        var silent = SiteFixtures.info
        silent.audioRows = []
        let env = TestEnvironment.make(siteMedia: FakeSiteResolver(info: silent), siteTools: FakeSiteTools(ready: true))
        let model = await env.startedModel()
        defer { model.stop() }
        await model.updateSettings { $0.siteVideo.defaultMode = .audio }
        let vm = MediaSheetViewModel(model: model, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        await vm.load()
        #expect(vm.siteMode == .video)
        #expect(vm.selectedSiteRow?.id == "v1080")
        // With audio available, the Audio default still wins.
        let env2 = TestEnvironment.make(siteMedia: FakeSiteResolver(info: SiteFixtures.info), siteTools: FakeSiteTools(ready: true))
        let model2 = await env2.startedModel()
        defer { model2.stop() }
        await model2.updateSettings { $0.siteVideo.defaultMode = .audio }
        let vm2 = MediaSheetViewModel(model: model2, candidate: MediaCandidate(url: SiteFixtures.page, kind: .sitePage, pageURL: SiteFixtures.page))
        await vm2.load()
        #expect(vm2.siteMode == .audio)
    }
}
