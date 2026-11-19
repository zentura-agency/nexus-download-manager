import Testing
import Foundation
import NexusCore
@testable import NexusMedia

@Suite("Media files are named after the page (B17)")
struct MediaNamingTests {
    @Test func streamTakesThePageTitleNotThePlaylistName() throws {
        let variant = MediaVariant(id: "1080", kind: .hls, url: URL(string: "https://cdn.example/0/hls-1080p-8cb25.m3u8")!,
                                   width: 1920, height: 1080, bandwidth: 2_760_000, codecs: nil,
                                   estimatedSizeBytes: nil, outputExtension: "mp4", label: "1080p")
        let candidate = MediaCandidate(url: URL(string: "https://cdn.example/0/hls.m3u8")!, kind: .hls,
                                       pageURL: URL(string: "https://www.videosite.example/watch/42"),
                                       pageTitle: "(3) Big Buck Bunny 4K - Videosite")
        let request = try MediaDownloadRequestBuilder.makeRequest(candidate: candidate, variant: variant)
        #expect(request.fileName == "Big Buck Bunny 4K [1080p].mp4")
    }

    @Test func withoutATitleTheURLNameIsKept() throws {
        let variant = MediaVariant(id: "a", kind: .directVideo, url: URL(string: "https://x.example/talk.mp4")!,
                                   outputExtension: "mp4", label: "Original")
        let candidate = MediaCandidate(url: variant.url, kind: .directVideo)
        #expect(try MediaDownloadRequestBuilder.makeRequest(candidate: candidate, variant: variant).fileName == "talk.mp4")
    }
}
