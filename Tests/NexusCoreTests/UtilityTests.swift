import Testing
import Foundation
@testable import NexusCore

@Suite("Retry policy")
struct RetryPolicyTests {
    @Test("Exponential backoff with cap, no jitter")
    func backoff() {
        let p = RetryPolicy(maxAttempts: 5, baseDelay: 1, maxDelay: 10, multiplier: 2, jitter: 0)
        #expect(p.delay(forAttempt: 1) == 1)
        #expect(p.delay(forAttempt: 2) == 2)
        #expect(p.delay(forAttempt: 3) == 4)
        #expect(p.delay(forAttempt: 5) == 10)
        #expect(p.delay(forAttempt: 9) == 10)
    }

    @Test("Jitter reduces delay within bounds")
    func jitter() {
        let p = RetryPolicy(maxAttempts: 5, baseDelay: 4, maxDelay: 60, multiplier: 2, jitter: 0.5)
        #expect(p.delay(forAttempt: 1, random: 0) == 4)
        #expect(p.delay(forAttempt: 1, random: 0.999) > 2)
        #expect(p.delay(forAttempt: 1, random: 0.999) <= 4)
    }

    @Test("Retry-After overrides computed delay")
    func retryAfter() {
        let p = RetryPolicy(maxAttempts: 3, baseDelay: 1, maxDelay: 30)
        #expect(p.delay(forAttempt: 1, retryAfter: 7) == 7)
        #expect(p.delay(forAttempt: 1, retryAfter: 900) == 30)
        #expect(RetryPolicy.parseRetryAfter("120") == 120)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let header = "Tue, 14 Nov 2023 22:13:27 GMT" // 1_700_000_000 is 22:13:20 GMT, so now + 7 s
        let parsed = RetryPolicy.parseRetryAfter(header, now: now)
        #expect(parsed != nil && abs((parsed ?? 0) - 7) < 1.5)
        #expect(RetryPolicy.parseRetryAfter("garbage") == nil)
    }

    @Test("Classification of retryable errors")
    func classification() {
        let p = RetryPolicy(maxAttempts: 2)
        #expect(p.shouldRetry(attempt: 1, error: URLError(.networkConnectionLost)))
        #expect(p.shouldRetry(attempt: 1, error: URLError(.timedOut)))
        #expect(p.shouldRetry(attempt: 1, error: NexusError.httpStatus(503)))
        #expect(p.shouldRetry(attempt: 1, error: NexusError.httpStatus(429)))
        #expect(!p.shouldRetry(attempt: 1, error: NexusError.httpStatus(404)))
        #expect(!p.shouldRetry(attempt: 1, error: NexusError.checksumMismatch(expected: "a", actual: "b")))
        #expect(!p.shouldRetry(attempt: 1, error: URLError(.cancelled)))
        #expect(!p.shouldRetry(attempt: 3, error: URLError(.timedOut)))
        #expect(!RetryPolicy.none.shouldRetry(attempt: 1, error: URLError(.timedOut)))
    }
}

@Suite("Progress and speed")
struct SpeedMeterTests {
    @Test("Windowed rate reflects recorded bytes")
    func rate() {
        var m = SpeedMeter(window: 5, smoothing: 0)
        for t in 0..<5 { m.record(bytes: 1_000_000, at: Double(t)) }
        let r = m.rate(at: 5)
        #expect(r > 900_000 && r < 1_300_000, "rate \(r)")
    }

    @Test("Rate decays to zero after the window")
    func decay() {
        var m = SpeedMeter(window: 2, smoothing: 0)
        m.record(bytes: 10_000, at: 0)
        #expect(m.rate(at: 10) == 0)
    }

    @Test("ETA")
    func eta() {
        #expect(SpeedMeter.eta(remaining: 1000, rate: 100) == 10)
        #expect(SpeedMeter.eta(remaining: nil, rate: 100) == nil)
        #expect(SpeedMeter.eta(remaining: 1000, rate: 0) == nil)
    }

    @Test("Fraction completed")
    func fraction() throws {
        let url = try #require(URL(string: "https://e.com/f"))
        var item = DownloadItem(url: url, fileName: "f", destinationDirectory: "/tmp")
        #expect(item.fractionCompleted == nil)
        item.totalBytes = 200
        item.downloadedBytes = 50
        #expect(item.fractionCompleted == 0.25)
        #expect(item.remainingBytes == 150)
        item.downloadedBytes = 400
        #expect(item.fractionCompleted == 1)
    }
}

@Suite("Rate limiter")
struct RateLimiterTests {
    @Test("Unlimited limiter never waits")
    func unlimited() async throws {
        let l = RateLimiter(bytesPerSecond: 0)
        let start = MonotonicClock.now()
        for _ in 0..<1000 { try await l.consume(1 << 20) }
        #expect(MonotonicClock.now() - start < 0.5)
    }

    @Test("Limits throughput approximately")
    func limited() async throws {
        let l = RateLimiter(bytesPerSecond: 200_000, burstSeconds: 0.1)
        let start = MonotonicClock.now()
        for _ in 0..<10 { try await l.consume(50_000) } // 500 KB at 200 KB/s ≈ 2.4 s minus burst
        let elapsed = MonotonicClock.now() - start
        #expect(elapsed > 1.8, "elapsed \(elapsed)")
        #expect(elapsed < 4.0, "elapsed \(elapsed)")
    }

    @Test("Honors cancellation")
    func cancellation() async {
        let l = RateLimiter(bytesPerSecond: 1_000)
        let task = Task { try await l.consume(10_000_000) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }
}

@Suite("Event broadcaster")
struct EventBroadcasterTests {
    @Test("Delivers to multiple subscribers and cleans up")
    func multicast() async {
        let b = EventBroadcaster<Int>()
        let s1 = b.stream()
        let s2 = b.stream()
        #expect(b.subscriberCount == 2)
        b.send(1)
        b.send(2)
        b.finish()
        var a: [Int] = []
        for await v in s1 { a.append(v) }
        var c: [Int] = []
        for await v in s2 { c.append(v) }
        #expect(a == [1, 2])
        #expect(c == [1, 2])
        #expect(b.subscriberCount == 0)
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test("Defaults match the product specification")
    func defaults() {
        let s = AppSettings.default
        #expect(s.downloads.connectionsPerDownload == 8)
        #expect(s.general.theme == .system)
        #expect(s.general.fileConflictPolicy == .rename)
        // Update checks are on by default since the GitHub release feed exists (decision 2026-11-29).
        #expect(s.privacy.checkForUpdates == true)
        #expect(s.torrents.globalUploadLimit > 0, "seeding must not saturate bandwidth by default")
        #expect(s.torrents.seedRatioLimit == 1.0)
    }

    @Test("Update checks: the old default \"off\" becomes on once; an \"off\" chosen since is kept")
    func updateCheckMigration() throws {
        let old = try JSONDecoder().decode(PrivacySettings.self, from: Data(#"{"checkForUpdates":false}"#.utf8))
        #expect(old.checkForUpdates == true)
        #expect(old.updateChecksDecided == true)
        let chosen = try JSONDecoder().decode(PrivacySettings.self, from: Data(#"{"checkForUpdates":false,"updateChecksDecided":true}"#.utf8))
        #expect(chosen.checkForUpdates == false)
        let roundTrip = try JSONDecoder().decode(PrivacySettings.self, from: JSONEncoder().encode(chosen))
        #expect(roundTrip.checkForUpdates == false)
    }

    @Test("Sanitization clamps out-of-range values")
    func clamp() {
        var s = AppSettings()
        s.downloads.connectionsPerDownload = 999
        s.downloads.maxConcurrentDownloads = 0
        s.torrents.listenPort = 70_000
        s.browser.excludedExtensions = [".EXE ", "Zip"]
        let c = s.sanitized()
        #expect(c.downloads.connectionsPerDownload == 32)
        #expect(c.downloads.maxConcurrentDownloads == 1)
        #expect(c.torrents.listenPort == 0)
        #expect(c.browser.excludedExtensions == ["exe", "zip"])
    }

    @Test("Decoding tolerates missing and unknown keys")
    func tolerantDecoding() throws {
        let json = #"{"general":{"theme":"dark","futureKey":1},"downloads":{},"unknownSection":{"a":1}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(s.general.theme == .dark)
        #expect(s.general.keepRunningInMenuBar == true)
        #expect(s.downloads.connectionsPerDownload == 8)
        #expect(s.torrents.enableDHT == true)
    }

    @Test("Explicit null seed limits survive a round trip")
    func nullLimits() throws {
        var s = AppSettings()
        s.torrents.seedRatioLimit = nil
        s.torrents.seedTimeLimitMinutes = nil
        let data = try JSONEncoder().encode(s)
        let d = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(d.torrents.seedRatioLimit == nil)
        #expect(d.torrents.seedTimeLimitMinutes == nil)
        #expect(d == s)
    }

    @Test("SettingsService persists, sanitizes and broadcasts theme changes")
    func service() async throws {
        let repo = InMemorySettingsRepository()
        let svc = SettingsService(repository: repo)
        let stream = svc.changes()
        try await svc.update { $0.general.theme = .dark }
        try await svc.update { $0.downloads.connectionsPerDownload = 100 }
        let stored = try await repo.load()
        #expect(stored.general.theme == .dark)
        #expect(stored.downloads.connectionsPerDownload == 32)
        var it = stream.makeAsyncIterator()
        let first = await it.next()
        #expect(first?.general.theme == .dark)
    }
}

@Suite("Classification and formatting")
struct ClassificationTests {
    @Test(arguments: [
        ("setup.dmg", CategoryClassifier.programsID), ("movie.MKV", CategoryClassifier.videosID),
        ("song.flac", CategoryClassifier.musicID), ("paper.pdf", CategoryClassifier.documentsID),
        ("src.tar.gz", CategoryClassifier.archivesID), ("data.xyz", CategoryClassifier.othersID),
        ("noext", CategoryClassifier.othersID),
    ])
    func classify(name: String, expected: Int64) {
        #expect(CategoryClassifier.classify(fileName: name) == expected)
    }

    @Test func mime() {
        #expect(CategoryClassifier.classify(mimeType: "video/mp4") == CategoryClassifier.videosID)
        #expect(CategoryClassifier.classify(mimeType: "application/vnd.apple.mpegurl") == CategoryClassifier.videosID)
        #expect(CategoryClassifier.classify(mimeType: "application/x-weird") == nil)
    }

    @Test func formatting() {
        #expect(Formatting.duration(65) == "1m 5s")
        #expect(Formatting.duration(3_700) == "1h 1m")
        #expect(Formatting.duration(nil) == "—")
        #expect(Formatting.parseByteCount("1.5 MB") == 1_572_864)
        #expect(Formatting.parseByteCount("512k") == 524_288)
        #expect(Formatting.parseByteCount("100") == 100)
        #expect(Formatting.parseByteCount("-1") == nil)
        #expect(Formatting.speed(0) == "—")
    }

    @Test("Piece map bit access")
    func pieceMap() {
        let map = TorrentPieceMap(pieceCount: 10, have: Data([0b1010_0000, 0b0100_0000]))
        #expect(map.hasPiece(0))
        #expect(!map.hasPiece(1))
        #expect(map.hasPiece(2))
        #expect(map.hasPiece(9))
        #expect(!map.hasPiece(10))
        #expect(map.completedCount == 3)
    }

    @Test("Paths honor NEXUS_DATA_DIR")
    func paths() {
        let p = AppPaths.current(environment: ["NEXUS_DATA_DIR": "/tmp/nexus-test-root"])
        #expect(p.databaseURL.path == "/tmp/nexus-test-root/database.sqlite")
        let def = AppPaths.current(environment: [:])
        #expect(def.databaseURL.path.hasSuffix("Library/Application Support/NexusDownloadManager/database.sqlite"))
        #expect(def.ipcSocketURL.path.utf8.count < 104)
    }

    @Test("Schedule weekday mask")
    func weekdays() {
        let s = DownloadSchedule(id: 1, name: "x", startMinute: 60, weekdayMask: 0b000_0011)
        #expect(s.runsOn(weekday: 1))
        #expect(s.runsOn(weekday: 2))
        #expect(!s.runsOn(weekday: 3))
    }
}
