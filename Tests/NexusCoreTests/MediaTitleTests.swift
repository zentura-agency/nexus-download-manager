import Testing
import Foundation
@testable import NexusCore

@Suite("Media titles for file names (B17)")
struct MediaTitleTests {
    @Test func stripsCountersAndSiteNames() {
        let yt = URL(string: "https://www.youtube.com/watch?v=x")
        #expect(MediaTitle.clean("(23) Big Buck Bunny 60fps 4K - YouTube", pageURL: yt) == "Big Buck Bunny 60fps 4K")
        #expect(MediaTitle.clean("Clip of the day | Vimeo", pageURL: URL(string: "https://vimeo.com/1")) == "Clip of the day")
        #expect(MediaTitle.clean("Big Buck Bunny : Free Download — Internet Archive", pageURL: URL(string: "https://archive.org/details/x"))
                == "Big Buck Bunny : Free Download")
        #expect(MediaTitle.clean("Talk - Speaker Name", pageURL: URL(string: "https://example.org/")) == "Talk - Speaker Name",
                "a dash that is part of the title stays")
    }

    @Test func neverInventsATitle() {
        #expect(MediaTitle.clean("YouTube", pageURL: URL(string: "https://www.youtube.com/")) == nil)
        #expect(MediaTitle.clean("   ", pageURL: nil) == nil)
        #expect(MediaTitle.clean(nil, pageURL: nil) == nil)
    }
}

@Suite("Readable error messages (U4)")
struct ReadableErrorTests {
    @Test func diskSpaceUsesReadableSizes() {
        let text = NexusError.insufficientDiskSpace(required: 100_663_296, available: 20_262_912).errorDescription ?? ""
        #expect(text.contains("MB"))
        #expect(!text.contains("100663296"))
        #expect(text.contains("Choose another folder"))
        #expect(NexusError.insufficientDiskSpace(required: 0, available: 0).errorDescription == "Not enough disk space on the destination drive.")
    }
}

@Suite("Effective simultaneous downloads (U2)")
struct EffectiveConcurrencyTests {
    private func q(_ name: String, _ n: Int, running: Bool = true) -> DownloadQueueInfo {
        DownloadQueueInfo(id: 1, name: name, maxConcurrent: n, isDefault: true, isRunning: running)
    }
    @Test func explainsTheLowerLimit() {
        let capped = EffectiveConcurrency(globalLimit: 15, queues: [q("Main Queue", 4)])
        #expect(capped.effective == 4)
        #expect(capped.limitingQueue == "Main Queue")
        #expect(capped.explanation.contains("“Main Queue” queue allows 4"))
        let fine = EffectiveConcurrency(globalLimit: 4, queues: [q("Main Queue", 15)])
        #expect(fine.effective == 4 && fine.limitingQueue == nil)
        #expect(EffectiveConcurrency(globalLimit: 8, queues: [q("Main", 4, running: false)]).effective == 0)
    }
}

@Suite("Titles become safe file names without losing text (B32)")
struct TitleFileNameTests {
    @Test func separatorsAreContentNotPaths() {
        let name = FilenameSanitizer.sanitizeTitle("বাংলা শিরোনাম: বিড়াল ও কুকুর / \\ : * ? \" < > | ✓.webm")
        #expect(name.hasPrefix("বাংলা শিরোনাম -"), "\(name)")
        #expect(name.contains("বিড়াল ও কুকুর"))
        #expect(!name.contains("/") && !name.contains(":"))
        #expect(name.hasSuffix(".webm"))
        #expect(FilenameSanitizer.sanitizeTitle("AC/DC - Live: 1991.mp4") == "AC-DC - Live - 1991.mp4")
        #expect(FilenameSanitizer.sanitizeTitle("../../etc/passwd") == "..-..-etc-passwd".drop(while: { $0 == "." }).description)
        let long = FilenameSanitizer.sanitizeTitle(String(repeating: "শ", count: 400) + ".mp4")
        #expect(long.utf8.count <= 255 && long.hasSuffix(".mp4"))
    }
}

@Suite("Long post titles become short file names (U10)")
struct LongTitleTests {
    @Test func xPostTitle() {
        let raw = "NASA on X: \"These baby stars are going straight to the top of the charts 🌟 A new album from @ChandraXray collects snapshots of baby stars across the galaxy and beyond and transforms that data into sound. Press play: https://t.co/CY9PIlVZOq https://t.co/abc\" / X"
        let t = MediaTitle.clean(raw, pageURL: URL(string: "https://x.com/NASA/status/1")) ?? ""
        #expect(t.count <= MediaTitle.maxLength + 1, "\(t)")
        #expect(t.hasPrefix("NASA on X"))
        #expect(!t.contains("https"))
        #expect(MediaTitle.clean("Buster gets busted", pageURL: nil) == "Buster gets busted", "short titles unchanged")
    }
}
