import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusSiteMedia

@Suite("SiteMediaResolver", .serialized)
struct SiteMediaResolverTests {
    func resolver(_ engine: FakeEngine, updater: (any SiteEngineUpdating)? = nil, timeout: TimeInterval = 90) -> SiteMediaResolver {
        SiteMediaResolver(toolchains: FixedToolchain(value: engine.toolchain),
                          temporaryRoot: engine.root.appendingPathComponent("Temp", isDirectory: true),
                          updater: updater, timeout: timeout,
                          termination: ChildTerminationPolicy(interruptGrace: 0.5, terminateGrace: 0.5))
    }

    @Test("Runs -J with the canonical URL last, plans rows, adds warning notices, cleans its folder")
    func resolves() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("youtube.json", as: "info.json")
        try engine.write("stderr.txt", "WARNING: [youtube] BaW_jenozKc: YouTube is forcing SABR streaming for this client.\n")
        let info = try await resolver(engine).resolve(
            pageURL: URL(string: "https://youtu.be/BaW_jenozKc?si=tracking")!, cookieHeader: nil, userAgent: nil)
        #expect(info.site == .youtube)
        #expect(info.pageURL.absoluteString == "https://www.youtube.com/watch?v=BaW_jenozKc")
        #expect(info.engineVersion == "2026.10.26")
        #expect(info.videoRows.first?.label == "2160p")
        #expect(info.notices.first == "Some qualities may be missing (YouTube restriction).")
        // No ffmpeg in this toolchain: compatible rows.
        #expect(info.videoRows.first { $0.label == "1080p" }?.variant.mux == .avfoundation)
        let argv = try #require(engine.argvRuns().first)
        #expect(argv.suffix(3) == ["-J", "--", "https://www.youtube.com/watch?v=BaW_jenozKc"])
        let temp = engine.root.appendingPathComponent("Temp")
        #expect((try FileManager.default.contentsOfDirectory(atPath: temp.path)).isEmpty)
    }

    @Test("YouTube runs without cookies first and uses them only after a sign-in error")
    func youtubeCookiesLater() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("youtube.json", as: "info.json")
        try engine.write("stderr-without-cookies.txt", "ERROR: [youtube] BaW_jenozKc: Sign in to confirm you're not a bot.\n")
        let info = try await resolver(engine).resolve(pageURL: URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!,
                                                      cookieHeader: "SID=abc", userAgent: "UA")
        #expect(!info.videoRows.isEmpty)
        let runs = engine.argvRuns()
        #expect(runs.count == 2)
        #expect(!runs[0].contains("--cookies"))
        #expect(runs[1].contains("--cookies"))
        #expect(runs[1][runs[1].firstIndex(of: "--add-headers")! + 1] == "User-Agent:UA")

        // Without opted-in cookies the sign-in error is final.
        let engine2 = try FakeEngine()
        try engine2.write("stderr-without-cookies.txt", "ERROR: [youtube] BaW_jenozKc: Sign in to confirm you're not a bot.\n")
        await #expect(throws: NexusError.siteMedia(.botCheck, StderrClassifier.message(for: .botCheck, site: .youtube))) {
            _ = try await resolver(engine2).resolve(pageURL: URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!,
                                                    cookieHeader: nil, userAgent: nil)
        }
        #expect(engine2.argvRuns().count == 1)
    }

    @Test("No formats with cookies: retried once without cookies")
    func noFormatsWithCookies() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("facebook.json", as: "info.json")
        try engine.write("stderr-with-cookies.txt", "ERROR: [facebook] 1: Requested format is not available\n")
        let info = try await resolver(engine).resolve(pageURL: URL(string: "https://www.facebook.com/reel/1153342359184467")!,
                                                      cookieHeader: "c_user=1; xs=2", userAgent: "UA")
        #expect(info.site == .facebook)
        let runs = engine.argvRuns()
        #expect(runs.count == 2)
        #expect(runs[0].contains("--cookies"))
        #expect(!runs[1].contains("--cookies"))
    }

    @Test("Other sites use the opted-in cookies from the first run; the cookie file is gone afterwards")
    func instagramCookiesFirst() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("instagram.json", as: "info.json")
        let info = try await resolver(engine).resolve(pageURL: URL(string: "https://www.instagram.com/reel/C0carousel1/?igsh=x")!,
                                                      cookieHeader: "sessionid=s3cr3t", userAgent: "UA")
        #expect(info.additionalItemCount == 2)
        let argv = try #require(engine.argvRuns().first)
        #expect(argv.contains("--cookies"))
        #expect(!argv.contains { $0.contains("s3cr3t") })
        #expect(engine.records("cookies-seen").first?.contains(".instagram.com\tTRUE\t/\tTRUE") == true)
        let temp = engine.root.appendingPathComponent("Temp")
        #expect((try FileManager.default.contentsOfDirectory(atPath: temp.path)).isEmpty)
    }

    @Test("Errors: DRM page → protected state; sign-in error without cookies; unsupported URL never runs")
    func errors() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("youtube_drm.json", as: "info.json")
        let drm = try await resolver(engine).resolve(pageURL: URL(string: "https://www.youtube.com/watch?v=drmDRMdrm01")!,
                                                     cookieHeader: nil, userAgent: nil)
        #expect(drm.isProtected)

        try engine.write("exit-code", "1")
        try engine.write("stderr.txt", "ERROR: [twitter] 1: NSFW tweet requires authentication\n")
        await #expect(throws: NexusError.siteMedia(.loginRequired, "X requires you to be signed in to view this.")) {
            _ = try await resolver(engine).resolve(pageURL: URL(string: "https://twitter.com/NASA/status/1712345678901234567")!,
                                                   cookieHeader: nil, userAgent: nil)
        }
        let before = engine.argvRuns().count
        await #expect(throws: NexusError.self) {
            _ = try await resolver(engine).resolve(pageURL: URL(string: "file:///etc/passwd")!, cookieHeader: nil, userAgent: nil)
        }
        await #expect(throws: NexusError.self) {
            _ = try await resolver(engine).resolve(pageURL: URL(string: "https://user:pw@www.youtube.com/watch?v=BaW_jenozKc")!,
                                                   cookieHeader: nil, userAgent: nil)
        }
        #expect(engine.argvRuns().count == before)
        // A look-alike host is read as an ordinary page (explicit "Find Videos" only), with no session.
        _ = try? await resolver(engine).resolve(pageURL: URL(string: "https://youtube.com.evil.tld/watch?v=BaW_jenozKc")!,
                                                cookieHeader: "SID=secret", userAgent: "UA")
        let lookalike = try #require(engine.argvRuns().last)
        #expect(!lookalike.contains("--cookies"), "never the YouTube session")
        #expect(!lookalike.contains { $0.contains("SID=secret") })
        #expect(lookalike.contains("--flat-playlist"))
    }

    @Test("Too much output or a slow engine are plain errors")
    func limits() async throws {
        let engine = try FakeEngine()
        // A script that never finishes: the timeout stops it.
        try Data("#!/bin/sh\ntrap 'exit 130' INT\nwhile :; do sleep 0.05; done\n".utf8).write(to: engine.executable)
        await #expect(throws: NexusError.siteMedia(.network, "YouTube took too long to answer. Try again.")) {
            _ = try await resolver(engine, timeout: 0.5).resolve(
                pageURL: URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!, cookieHeader: nil, userAgent: nil)
        }
    }

    @Test("Site changed during resolve: one engine update, then the retry succeeds")
    func siteChangedRetry() async throws {
        let engine = try FakeEngine()
        try engine.copyFixture("dailymotion.json", as: "info.json")
        try engine.write("exit-code", "1")
        try engine.write("stderr.txt", "ERROR: [dailymotion] x8abc12: Unable to extract player config\n")
        let updater = FakeUpdater(result: true, onRefresh: {
            try? FileManager.default.removeItem(at: engine.binDirectory.appendingPathComponent("exit-code"))
            try? FileManager.default.removeItem(at: engine.binDirectory.appendingPathComponent("stderr.txt"))
        })
        let info = try await resolver(engine, updater: updater).resolve(
            pageURL: URL(string: "https://dai.ly/x8abc12")!, cookieHeader: nil, userAgent: nil)
        #expect(info.site == .dailymotion)
        #expect(updater.callCount == 1)
        #expect(engine.argvRuns().count == 2)
    }
}
