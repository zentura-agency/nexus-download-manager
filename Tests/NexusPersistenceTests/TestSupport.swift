import Foundation
import GRDB
import NexusCore
@testable import NexusPersistence

/// A temporary directory removed when the value is deinitialized.
final class TempDirectory: @unchecked Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexus-persistence-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    deinit { try? FileManager.default.removeItem(at: url) }
}

enum Fixtures {
    static func url(_ path: String = UUID().uuidString) -> URL {
        URL(string: "https://example.test/files/\(path).zip")!
    }

    /// A download with every optional field populated.
    static func fullDownload(queueID: Int64? = nil, position: Int = 0, status: DownloadStatus = .downloading) -> DownloadItem {
        DownloadItem(
            kind: .hls, source: .browser,
            url: url(),
            finalURL: URL(string: "https://cdn.example.test/final/file.zip?token=abc")!,
            referrer: URL(string: "https://example.test/page")!,
            fileName: "file.zip", destinationDirectory: "/tmp/nexus-downloads",
            categoryID: CategoryClassifier.archivesID, queueID: queueID, queuePosition: position,
            priority: .high, status: status,
            totalBytes: 10_000_000, downloadedBytes: 1234,
            maxConnections: 16, supportsRanges: true,
            etag: "\"abc123\"", lastModified: "Wed, 21 Oct 2015 07:28:00 GMT",
            mimeType: "application/zip", httpStatus: 206, errorMessage: "transient",
            expectedSHA256: String(repeating: "a", count: 64), actualSHA256: String(repeating: "b", count: 64),
            speedLimit: 500_000, userAgent: "Nexus/Test",
            hasCredentials: true, hasCookies: true, retryCount: 3,
            mediaVariantJSON: "{\"height\":1080}",
            createdAt: Date(), updatedAt: Date().addingTimeInterval(1),
            startedAt: Date().addingTimeInterval(2), completedAt: Date().addingTimeInterval(3))
    }

    /// A download with every optional field nil.
    static func minimalDownload(url: URL = Fixtures.url(), status: DownloadStatus = .created,
                                queueID: Int64? = nil, position: Int = 0, createdAt: Date = Date()) -> DownloadItem {
        DownloadItem(url: url, fileName: "minimal.bin", destinationDirectory: "/tmp/nexus-downloads",
                     queueID: queueID, queuePosition: position, status: status, createdAt: createdAt, updatedAt: createdAt)
    }

    static func hexHash(_ seed: Int, length: Int = 40) -> String {
        let base = String(format: "%08x", seed)
        return String(repeating: base, count: length / base.count + 1).prefix(length).lowercased()
    }

    static func fullTorrent(seeding: SeedingPolicy = .custom(ratio: 2.5, minutes: 90), seed: Int = 1) -> TorrentItem {
        TorrentItem(
            infoHash: hexHash(seed), infoHashV1: hexHash(seed), infoHashV2: hexHash(seed, length: 64),
            name: "Ubuntu ISO \(seed)", magnetURI: "magnet:?xt=urn:btih:\(hexHash(seed))",
            savePath: "/tmp/nexus-torrents", state: .seeding, isPaused: true, hasMetadata: true,
            protocolVersion: .hybrid, isPrivate: true,
            totalWanted: 4_000, totalSize: 5_000, totalWantedDone: 3_000, progress: 0.75,
            downloadedBytes: 3_500, uploadedBytes: 9_000, pieceCount: 20, pieceLength: 256,
            comment: "comment", createdBy: "mktorrent", creationDate: Date().addingTimeInterval(-86_400),
            isSequential: true, downloadLimit: 1_000, uploadLimit: 2_000, maxConnections: 50,
            downloadPriority: .high, uploadPriority: .low, seedingPolicy: seeding,
            categoryID: CategoryClassifier.videosID, queuePosition: 2, activeSeconds: 100, seedingSeconds: 50,
            errorMessage: "tracker error", addedAt: Date(), completedAt: Date().addingTimeInterval(10),
            updatedAt: Date().addingTimeInterval(20))
    }

    static func minimalTorrent(seed: Int = 2) -> TorrentItem {
        TorrentItem(infoHash: hexHash(seed), name: "Minimal \(seed)", savePath: "/tmp/nexus-torrents")
    }
}

extension DatabaseManager {
    /// Synchronous helper for assertions on raw SQL.
    func rawRead<T>(_ block: (Database) throws -> T) throws -> T {
        try writer.read(block)
    }
}
