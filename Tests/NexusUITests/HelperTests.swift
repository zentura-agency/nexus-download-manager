import Testing
import AppKit
@testable import NexusCore
@testable import NexusUI

@Suite("Pure UI helpers")
struct HelperTests {
    @Test("Incoming URLs and text are classified")
    func incomingContent() {
        let torrent = URL(fileURLWithPath: "/tmp/a.torrent")
        let result = IncomingContentParser.classify(urls: [URL(string: "https://x.example/a.zip")!, torrent,
                                                           URL(string: "mailto:me@example.com")!])
        #expect(result.first == .torrentFiles([torrent]))
        #expect(result.contains(.download(url: URL(string: "https://x.example/a.zip")!, referrer: nil, fileName: nil)))
        #expect(result.contains { if case .unsupported = $0 { return true } else { return false } })

        let scheme = URL(string: "nexusdm://add?url=https%3A%2F%2Fcdn.example%2Ff.iso&filename=..%2Fevil.iso&referrer=https%3A%2F%2Fexample.com")!
        #expect(IncomingContentParser.classifyAppScheme(scheme) ==
                .download(url: URL(string: "https://cdn.example/f.iso")!, referrer: URL(string: "https://example.com"), fileName: "evil.iso"))
        #expect(IncomingContentParser.classify(text: Fixtures.magnet + "\n") == .magnet(Fixtures.magnet))
        #expect(IncomingContentParser.classify(text: "https://a.example/1\nhttps://a.example/2") == .batch("https://a.example/1\nhttps://a.example/2"))
        #expect(IncomingContentParser.classify(text: "example.com/file.zip") == .download(url: URL(string: "https://example.com/file.zip")!, referrer: nil, fileName: nil))
        #expect(IncomingContentParser.classify(text: "   ") == nil)
    }

    @Test("File tree builds folders first and skips pad files")
    func fileTree() throws {
        let tree = FileTree.build(Fixtures.metadata.files)
        #expect(tree.count == 1)
        let root = try #require(tree.first)
        #expect(root.name == "Ubuntu")
        #expect(root.size == 2_900)
        #expect(root.children?.map(\.name) == ["extras", "README.txt", "ubuntu.iso"])
        #expect(root.fileIndices.sorted() == [0, 1, 2])

        var priorities: [Int: TorrentFilePriority] = [:]
        #expect(FileTree.checkState(of: root, priorities: priorities) == .on)
        let readme = try #require(root.children?.first { $0.name == "README.txt" })
        priorities = FileTree.toggling(readme, in: priorities)
        #expect(priorities[1] == .skip)
        #expect(FileTree.checkState(of: root, priorities: priorities) == .mixed)
        #expect(FileTree.uniformPriority(of: root, priorities: priorities) == nil)
        priorities = FileTree.toggling(root, in: priorities)
        #expect(FileTree.checkState(of: root, priorities: priorities) == .on, "toggling a mixed folder selects everything")
        priorities = FileTree.toggling(root, in: priorities)
        #expect(FileTree.checkState(of: root, priorities: priorities) == .off)
        #expect(FileTree.selectedSize(Fixtures.metadata.files, priorities: priorities) == 0)
        #expect(FileTree.selectedSize(Fixtures.metadata.files, priorities: [:]) == 2_900)
    }

    @Test("Piece map buckets pieces into cells and counts states")
    func pieceMap() {
        let map = TorrentPieceMap(pieceCount: 16, have: Data([0xFF, 0x0F]), downloading: [4, 8])
        let cells = PieceMapLayout.cells(for: map, maxCells: 100)
        #expect(cells.count == 16)
        #expect(cells[0] == .have)
        #expect(cells[4] == .downloading)
        #expect(cells[9] == .missing)
        #expect(cells[15] == .have)
        let bucketed = PieceMapLayout.cells(for: map, maxCells: 4)
        #expect(bucketed == [.have, .downloading, .downloading, .have])
        let counts = PieceMapLayout.counts(for: map)
        #expect(counts.have == 12)
        #expect(counts.downloading == 1)
        #expect(counts.missing == 3)
        let half = TorrentPieceMap(pieceCount: 4, have: Data([0b1000_0000]))
        #expect(PieceMapLayout.cells(for: half, maxCells: 2) == [.partial, .missing])
    }

    @Test("Segment layout positions ranges proportionally")
    func segmentLayout() {
        let segments = [SegmentProgress(index: 1, start: 500, end: 999, downloaded: 250, isActive: true),
                        SegmentProgress(index: 0, start: 0, end: 499, downloaded: 500, isActive: false),
                        SegmentProgress(index: 9, start: 10, end: 5, downloaded: 0, isActive: false)]
        let layouts = SegmentLayout.layouts(for: segments, totalBytes: 1_000)
        #expect(layouts.map(\.index) == [0, 1])
        #expect(layouts[0].x == 0)
        #expect(layouts[0].width == 0.5)
        #expect(layouts[0].fill == 1)
        #expect(layouts[1].x == 0.5)
        #expect(layouts[1].fill == 0.5)
        #expect(SegmentLayout.layouts(for: segments, totalBytes: nil).count == 2)
        #expect(SegmentLayout.layouts(for: [], totalBytes: 10).isEmpty)
    }

    @Test("Peer addresses are masked unless revealed")
    func peerMasking() {
        #expect(PeerAddressFormatter.display("192.168.1.20", reveal: false) == "192.168.1.x")
        #expect(PeerAddressFormatter.display("192.168.1.20", reveal: true) == "192.168.1.20")
        #expect(PeerAddressFormatter.display("2001:db8::1", reveal: false) == "2001:db8::xxxx")
    }

    @Test("Magnet links are built from info-hashes when none is stored")
    func magnetLinks() {
        var item = Fixtures.torrent("My Show S01", hash: "abcdefabcdefabcdefabcdefabcdefabcdefabcd")
        #expect(TorrentLinks.magnet(for: item) == "magnet:?xt=urn:btih:abcdefabcdefabcdefabcdefabcdefabcdefabcd&dn=My%20Show%20S01")
        item.magnetURI = Fixtures.magnet
        #expect(TorrentLinks.magnet(for: item) == Fixtures.magnet)
    }

    @Test("Schedule drafts round-trip and validate")
    func scheduleDraft() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let schedule = DownloadSchedule(id: 4, name: "Night", queueID: 2, startMinute: 90, stopMinute: 400,
                                        weekdayMask: 0b100_0001, postCompletionAction: .sleep, bandwidthLimit: 1_048_576)
        let draft = ScheduleDraft(schedule: schedule, calendar: calendar)
        #expect(draft.weekdays == [1, 7])
        #expect(draft.hasStop)
        #expect(draft.hasBandwidthLimit)
        let rebuilt = try draft.makeSchedule(calendar: calendar)
        #expect(rebuilt.startMinute == 90)
        #expect(rebuilt.stopMinute == 400)
        #expect(rebuilt.weekdayMask == 0b100_0001)
        #expect(rebuilt.bandwidthLimit == 1_048_576)
        #expect(rebuilt.postCompletionAction == .sleep)
        var bad = draft
        bad.weekdays = []
        bad.name = " "
        #expect(bad.problems.count == 2)
        #expect(throws: NexusError.self) { try bad.makeSchedule(calendar: calendar) }
        var once = draft
        once.repeats = false
        #expect(try once.makeSchedule(calendar: calendar).weekdayMask == 0)
        #expect(ScheduleTime.label(minutes: 75) == "01:15")
        let summary = SchedulerViewModel.summary(of: schedule, queueName: "Night", calendar: calendar)
        #expect(summary.hasPrefix("Sun, Sat 01:30–06:40 · Night · limit "))
        #expect(summary.hasSuffix(" · then Sleep Mac"))
        #expect(draft.bandwidthLimitText == "1 MB")
        for bytes: Int64 in [1, 1023, 1024, 1_500_000, 3 << 20, 5 << 30] {
            #expect(Formatting.parseByteCount(EditableByteCount.text(for: bytes)) == bytes)
        }
    }

    @Test("Queue reordering moves items like List.onMove")
    func reordering() {
        let ids = (0..<5).map { _ in UUID() }
        #expect(SchedulerViewModel.reordered(ids, from: IndexSet(integer: 0), to: 3) == [ids[1], ids[2], ids[0], ids[3], ids[4]])
        #expect(SchedulerViewModel.reordered(ids, from: IndexSet(integer: 4), to: 0) == [ids[4], ids[0], ids[1], ids[2], ids[3]])
        #expect(SchedulerViewModel.reordered(ids, from: IndexSet([1, 2]), to: 5) == [ids[0], ids[3], ids[4], ids[1], ids[2]])
    }

    @Test("Add Download validation")
    func addDownloadValidation() {
        #expect(AddDownloadViewModel.validationProblems(urlText: "https://ok.example/a", expectedSHA256: "", speedLimitText: "").isEmpty)
        #expect(AddDownloadViewModel.validationProblems(urlText: "file:///etc/passwd", expectedSHA256: "", speedLimitText: "").count == 1)
        #expect(AddDownloadViewModel.validationProblems(urlText: "https://ok.example/a", expectedSHA256: "xyz", speedLimitText: "").count == 1)
        #expect(AddDownloadViewModel.validationProblems(urlText: "https://ok.example/a", expectedSHA256: "", speedLimitText: "fast").count == 1)
        #expect(AddDownloadViewModel.isValidSHA256(String(repeating: "0f", count: 32)))
    }

    @Test("Add Download explains a rejected address in plain words")
    func addressProblemsInPlainWords() {
        func problems(_ text: String) -> [String] {
            AddDownloadViewModel.validationProblems(urlText: text, expectedSHA256: "", speedLimitText: "")
        }
        let notAnAddress = "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip."
        #expect(problems("not a web address") == [notAnAddress])
        for text in ["asdf", "word/with/path", "https://", "https://exa mple.com/x", "https:example.com", "://example.com"] {
            #expect(problems(text) == [notAnAddress], "\(text)")
        }
        #expect(problems("   ") == ["Type or paste a web address, like https://example.com/file.zip."])
        #expect(problems("magnet:?xt=urn:btih:abc") == ["That's a magnet link. Use File → Add Magnet Link instead."])
        #expect(problems("file:///etc/passwd")
                == ["Nexus can't download “file:” links. Use an address that starts with https://, http:// or ftp://."])
        #expect(problems("mailto:someone@example.com")
                == ["Nexus can't download “mailto:” links. Use an address that starts with https://, http:// or ftp://."])
        #expect(problems("https://example.com:99999/file.zip") == ["The port in this address must be a number from 1 to 65535."])
        #expect(problems("localhost:8080/file.zip") == ["Add https:// (or http://) at the start of the address."])
        #expect(problems("nas:5000/movies/file.mkv") == ["Add https:// (or http://) at the start of the address."])
        #expect(problems("example.com:8080/file.zip").isEmpty, "a dotted host and port is completed with https://")
        #expect(problems("https://example.com/\u{200B}file.zip")
                == ["The address contains invisible characters. Type it again, or copy it once more."])
        #expect(problems(String(repeating: "a", count: 40_000))
                == ["That address is too long. Check that you pasted only one address."])
        // No jargon: none of these says "URL", "host", "scheme" or "invalid".
        for text in ["not a web address", "asdf", "   ", "https://", "javascript:alert(1)", "https://example.com:0/a",
                     "https://exa mple.com\n/x", "https://example..com/x", "https://a.example.com/x\nhttps://b.example.com/y",
                     "Link: https://example.com/file.zip", "admin:secret@nas:5000/file.zip"] {
            for problem in problems(text) {
                #expect(["URL", "host", "scheme", "nvalid"].allSatisfy { !problem.contains($0) }, "\(text): \(problem)")
            }
        }
        // A page that isn't one video: the advice names only what Nexus can open on that site.
        #expect(AddDownloadViewModel.notASingleVideoMessage(.youtube).hasSuffix("Open the video, playlist or channel itself and copy its address."))
        #expect(AddDownloadViewModel.notASingleVideoMessage(.dailymotion).hasSuffix("Open the video or playlist itself and copy its address."))
        // Nexus opens Facebook videos and reels, not posts.
        #expect(AddDownloadViewModel.notASingleVideoMessage(.facebook).hasSuffix("Open the video or reel itself and copy its address."))
        for site in [SiteKind.instagram, .x, .linkedin] {
            let message = AddDownloadViewModel.notASingleVideoMessage(site)
            #expect(message.hasSuffix("Open the video or post itself and copy its address.") && !message.contains("channel"), "\(site)")
        }
        // Addresses that worked still do; credentials in the address are accepted (they fill Username and Password).
        #expect(problems("https://user:pw@example.com/a/file.zip").isEmpty)
        #expect(problems("example.com/file.zip").isEmpty)
    }

    @Test("Add Download's advice fits what was typed or pasted")
    func addressAdviceFitsTheText() {
        func problems(_ text: String) -> [String] {
            AddDownloadViewModel.validationProblems(urlText: text, expectedSHA256: "", speedLimitText: "")
        }
        let addScheme = "Add https:// (or http://) at the start of the address."
        let notAnAddress = "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip."
        // Text that already starts with http:, https: or ftp:, or names no host, isn't told to add https://.
        for text in ["http:5000", "https:8080/file.zip", "ftp:21/pub/file.zip", ":8080/file.zip"] {
            #expect(problems(text) == [notAnAddress], "\(text)")
        }
        // A phone or text-message link is named as such, even with a number after the colon.
        #expect(problems("tel:5551234") == ["Nexus can't download “tel:” links. Use an address that starts with https://, http:// or ftp://."])
        #expect(problems("sms:12345") == ["Nexus can't download “sms:” links. Use an address that starts with https://, http:// or ftp://."])
        // A label pasted with the address isn't called a kind of link.
        for text in ["Link: https://example.com/file.zip", "URL: https://example.com/file.zip", "Download: example.com/file.zip"] {
            #expect(problems(text) == [notAnAddress], "\(text)")
        }
        // A user name and password typed without https:// get the same advice whatever the password is.
        for text in ["admin:1234@nas:5000/file.zip", "admin:secret@nas:5000/file.zip", "user:pass@nas.local:8080/file.zip"] {
            #expect(problems(text) == [addScheme], "\(text)")
        }
        // Two addresses on separate lines: Batch Download adds them together.
        let several = "That's more than one address. Use File → Batch Download (⌘B) to add several at once."
        #expect(problems("https://example.com/a.zip\nhttps://example.com/b.zip") == [several])
        #expect(problems("Links:\r\nhttps://example.com/a.zip\r\n\r\nexample.org/b.zip") == [several])
        // A line break or an invisible character inside one address keeps its own advice.
        let hidden = "The address contains invisible characters. Type it again, or copy it once more."
        #expect(problems("https://exa mple.com\n/x") == [hidden])
        #expect(problems("https://example.com/a.zip\nnot an address") == [hidden])
        #expect(problems("https://example.com/\u{200B}a.zip\nhttps://example.com/b.zip") == [hidden])
        // Nexus opens Facebook videos and reels, not posts, so a post isn't told to open the post itself.
        let post = problems("https://www.facebook.com/NASA/posts/pfbid02abcDEFghiJKL")
        #expect(post.count == 1)
        #expect(post.first?.hasSuffix("Open the video or reel itself and copy its address.") == true, "\(post)")
    }

    @Test("Media helpers pick kinds and file names")
    func mediaHelpers() {
        let base = MediaVariant(id: "a", kind: .dash, url: URL(string: "https://x.example/a.mpd")!, outputExtension: ".webm", label: "a")
        #expect(MediaSheetViewModel.downloadKind(for: base) == .dash)
        var direct = base
        direct.kind = .directVideo
        #expect(MediaSheetViewModel.downloadKind(for: direct) == .http)
        #expect(MediaSheetViewModel.fileName(title: "Talk", variant: base) == "Talk.webm")
        var hd = base
        hd.height = 1080
        #expect(MediaSheetViewModel.fileName(title: "  ", variant: hd) == "Media [1080p].webm")
    }

    @Test("Category extension parsing")
    func categoryEditing() {
        #expect(CategoryEditing.parseExtensions(".PSD, ai  sketch,psd") == ["psd", "ai", "sketch"])
        var draft = CategoryDraft()
        #expect(!draft.problems.isEmpty)
        draft.name = "Design"
        draft.extensionsText = "psd, .AI"
        let c = draft.makeCategory()
        #expect(c.fileExtensions == ["psd", "ai"])
        #expect(c.directory == nil)
        #expect(!c.isBuiltIn)
    }

    @Test("Speed sample buffer keeps the newest samples")
    func speedBuffer() {
        var buffer = SpeedSampleBuffer(capacity: 120)
        for i in 0..<150 { buffer.append(download: Double(i), upload: -1, at: Date()) }
        #expect(buffer.samples.count == 120)
        #expect(buffer.samples.first?.download == 30)
        #expect(buffer.samples.last?.download == 149)
        #expect(buffer.samples.allSatisfy { $0.upload == 0 })
        #expect(Set(buffer.samples.map(\.id)).count == 120)
        #expect(buffer.peak == 149)
    }

    @Test("Clipboard links are only offered for download URLs")
    func clipboard() {
        #expect(ClipboardLinkDetector.downloadURL(in: "https://example.com/a.zip") != nil)
        #expect(ClipboardLinkDetector.downloadURL(in: "hello world") == nil)
        #expect(ClipboardLinkDetector.downloadURL(in: "javascript:alert(1)") == nil)
        #expect(ClipboardLinkDetector.downloadURL(in: "https://a.example\nhttps://b.example") == nil)
    }

    @Test("Seeding policy descriptions")
    func seeding() {
        #expect(SeedingPolicyText.describe(.useGlobal) == "Global limits")
        #expect(SeedingPolicyText.describe(.custom(ratio: 2, minutes: 60)) == "Stop at ratio 2.00 or 60 min")
    }
}

@Suite("Coordinator and notifications")
@MainActor
struct CoordinatorTests {
    @Test("Sheets presented while another is visible are queued")
    func sheetQueue() {
        let c = AppCoordinator()
        c.present(.batchAdd(""))
        c.present(.addDownload(AddDownloadPrefill()))
        c.present(.addDownload(AddDownloadPrefill()))
        #expect(c.sheet == .batchAdd(""))
        #expect(c.queuedSheets.count == 1)
        c.dismissSheet()
        c.sheetDidDismiss()
        #expect(c.sheet == .addDownload(AddDownloadPrefill()))
        #expect(c.queuedSheets.isEmpty)
    }

    @Test("Banners are capped and cancellations are not reported")
    func banners() {
        let c = AppCoordinator()
        c.bannerLifetime = nil
        for i in 0..<5 { c.report(NexusError.timeout, context: "op \(i)") }
        c.report(CancellationError(), context: "cancelled")
        #expect(c.banners.count == c.maxBanners)
        #expect(c.banners.last?.title == "op 4")
        if let id = c.banners.first?.id { c.dismissBanner(id) }
        #expect(c.banners.count == c.maxBanners - 1)
    }

    @Test("Notifications are a no-op without an app bundle")
    func notifications() async {
        #expect(NotificationManager.isAvailable == false)
        let manager = NotificationManager()
        await manager.notify(.completed, title: "Done", body: "file.zip", enabled: true)
        #expect(manager.authorization == .notDetermined)
        #expect(LoginItem.isSupported == false)
        #expect(throws: NexusError.self) { try LoginItem.setEnabled(true) }
    }
}
