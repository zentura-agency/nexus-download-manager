import Foundation
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("GRDBDownloadRepository")
struct DownloadRepositoryTests {
    let db: DatabaseManager
    let repo: GRDBDownloadRepository

    init() throws {
        db = try DatabaseManager.inMemory()
        repo = GRDBDownloadRepository(database: db)
    }

    @Test("Round-trips a download with every optional field set")
    func roundTripFull() async throws {
        let queue = try await GRDBQueueRepository(database: db).fetchDefault()
        let item = Fixtures.fullDownload(queueID: queue.id, position: 7)
        try await repo.insert(item)
        #expect(try await repo.fetch(id: item.id) == item)
    }

    @Test("Round-trips a download with every optional field nil")
    func roundTripMinimal() async throws {
        let item = Fixtures.minimalDownload()
        try await repo.insert(item)
        let fetched = try #require(try await repo.fetch(id: item.id))
        #expect(fetched == item)
        #expect(fetched.totalBytes == nil && fetched.supportsRanges == nil && fetched.finalURL == nil)
    }

    @Test("Insert of an existing id is rejected as duplicate; update of a missing id is notFound")
    func insertDuplicateAndUpdateMissing() async throws {
        let item = Fixtures.minimalDownload()
        try await repo.insert(item)
        await #expect(throws: NexusError.duplicate("download \(item.id.uuidString)")) { try await repo.insert(item) }
        await #expect(throws: NexusError.self) { try await repo.update(Fixtures.minimalDownload()) }
    }

    @Test("Update persists changed fields")
    func update() async throws {
        var item = Fixtures.minimalDownload()
        try await repo.insert(item)
        item.status = .failed
        item.errorMessage = "HTTP 500"
        item.totalBytes = 42
        item.supportsRanges = false
        item.completedAt = Date()
        try await repo.update(item)
        #expect(try await repo.fetch(id: item.id) == item)
    }

    @Test("fetchAll and fetch(statuses:)")
    func fetchByStatus() async throws {
        let base = Date()
        let a = Fixtures.minimalDownload(status: .paused, createdAt: base)
        let b = Fixtures.minimalDownload(status: .completed, createdAt: base.addingTimeInterval(1))
        let c = Fixtures.minimalDownload(status: .failed, createdAt: base.addingTimeInterval(2))
        for item in [c, a, b] { try await repo.insert(item) }
        #expect(try await repo.fetchAll().map(\.id) == [a.id, b.id, c.id])
        #expect(try await repo.fetch(statuses: [.paused, .failed]).map(\.id) == [a.id, c.id])
        #expect(try await repo.fetch(statuses: []).isEmpty)
    }

    @Test("findByURL returns the newest non-cancelled download")
    func findByURL() async throws {
        let url = Fixtures.url("dup")
        let base = Date()
        let old = Fixtures.minimalDownload(url: url, status: .completed, createdAt: base)
        let cancelled = Fixtures.minimalDownload(url: url, status: .cancelled, createdAt: base.addingTimeInterval(10))
        try await repo.insert(old)
        try await repo.insert(cancelled)
        #expect(try await repo.findByURL(url)?.id == old.id)
        let newer = Fixtures.minimalDownload(url: url, status: .paused, createdAt: base.addingTimeInterval(20))
        try await repo.insert(newer)
        #expect(try await repo.findByURL(url)?.id == newer.id)
        #expect(try await repo.findByURL(Fixtures.url("other")) == nil)
    }

    @Test("Only cancelled matches means no duplicate")
    func findByURLIgnoresCancelled() async throws {
        let url = Fixtures.url("cancelled-only")
        try await repo.insert(Fixtures.minimalDownload(url: url, status: .cancelled))
        #expect(try await repo.findByURL(url) == nil)
    }

    @Test("Segments: replace, fetch ordered, validation")
    func segments() async throws {
        let item = Fixtures.minimalDownload()
        try await repo.insert(item)
        let segments = [
            DownloadSegment(downloadID: item.id, index: 1, start: 50, end: 99, downloaded: 10),
            DownloadSegment(downloadID: item.id, index: 0, start: 0, end: 49, downloaded: 50),
        ]
        try await repo.replaceSegments(segments, for: item.id)
        #expect(try await repo.fetchSegments(for: item.id) == segments.sorted { $0.index < $1.index })
        let replacement = [DownloadSegment(downloadID: item.id, index: 0, start: 0, end: 99)]
        try await repo.replaceSegments(replacement, for: item.id)
        #expect(try await repo.fetchSegments(for: item.id) == replacement)
        await #expect(throws: NexusError.self) {
            try await repo.replaceSegments([DownloadSegment(downloadID: UUID(), index: 0, start: 0, end: 1)], for: item.id)
        }
        await #expect(throws: NexusError.self) {
            try await repo.replaceSegments([DownloadSegment(downloadID: item.id, index: 0, start: 10, end: 1)], for: item.id)
        }
    }

    @Test("saveProgress batches counters and segments, inserts split segments, skips deleted downloads")
    func saveProgress() async throws {
        let a = Fixtures.minimalDownload()
        let b = Fixtures.minimalDownload()
        try await repo.insert(a)
        try await repo.insert(b)
        try await repo.replaceSegments([
            DownloadSegment(downloadID: a.id, index: 0, start: 0, end: 99),
            DownloadSegment(downloadID: a.id, index: 1, start: 100, end: 199),
        ], for: a.id)
        let ghost = UUID()
        try await repo.saveProgress([
            DownloadProgressUpdate(downloadID: a.id, downloadedBytes: 130, segments: [
                DownloadSegment(downloadID: a.id, index: 0, start: 0, end: 99, downloaded: 100),
                DownloadSegment(downloadID: a.id, index: 1, start: 100, end: 149, downloaded: 30),
                DownloadSegment(downloadID: a.id, index: 2, start: 150, end: 199, downloaded: 0),
            ]),
            DownloadProgressUpdate(downloadID: b.id, downloadedBytes: 77, segments: []),
            DownloadProgressUpdate(downloadID: ghost, downloadedBytes: 5, segments: [
                DownloadSegment(downloadID: ghost, index: 0, start: 0, end: 9, downloaded: 5),
            ]),
        ])
        #expect(try await repo.fetch(id: a.id)?.downloadedBytes == 130)
        #expect(try await repo.fetch(id: b.id)?.downloadedBytes == 77)
        let segs = try await repo.fetchSegments(for: a.id)
        #expect(segs.map(\.downloaded) == [100, 30, 0])
        #expect(segs.map(\.end) == [99, 149, 199])
        #expect(try await repo.fetch(id: ghost) == nil)
        try await repo.saveProgress([])
    }

    @Test("saveProgress is atomic: an invalid update leaves earlier rows untouched")
    func saveProgressAtomic() async throws {
        let a = Fixtures.minimalDownload()
        try await repo.insert(a)
        await #expect(throws: NexusError.self) {
            try await repo.saveProgress([
                DownloadProgressUpdate(downloadID: a.id, downloadedBytes: 10, segments: []),
                DownloadProgressUpdate(downloadID: a.id, downloadedBytes: 20, segments: [
                    DownloadSegment(downloadID: a.id, index: 0, start: 5, end: 1),
                ]),
            ])
        }
        #expect(try await repo.fetch(id: a.id)?.downloadedBytes == 0)
    }

    @Test("Headers keep order and never persist sensitive headers")
    func headers() async throws {
        let item = Fixtures.minimalDownload()
        try await repo.insert(item)
        try await repo.replaceHeaders([
            HTTPHeader(name: "X-B", value: "2"),
            HTTPHeader(name: "Authorization", value: "Bearer secret"),
            HTTPHeader(name: "Cookie", value: "a=b"),
            HTTPHeader(name: "X-A", value: "1"),
            HTTPHeader(name: "proxy-authorization", value: "Basic x"),
        ], for: item.id)
        #expect(try await repo.fetchHeaders(for: item.id) == [HTTPHeader(name: "X-B", value: "2"), HTTPHeader(name: "X-A", value: "1")])
        let stored = try db.rawRead { try String.fetchAll($0, sql: "SELECT value FROM download_headers") }
        #expect(!stored.contains { $0.contains("secret") })
        try await repo.replaceHeaders([], for: item.id)
        #expect(try await repo.fetchHeaders(for: item.id).isEmpty)
    }

    @Test("reorder assigns contiguous positions; unlisted items follow in previous order")
    func reorder() async throws {
        let queueID = try await GRDBQueueRepository(database: db).fetchDefault().id
        let items = (0..<4).map { Fixtures.minimalDownload(queueID: queueID, position: $0) }
        for item in items { try await repo.insert(item) }
        let outsider = Fixtures.minimalDownload(queueID: nil, position: 99)
        try await repo.insert(outsider)
        try await repo.reorder(queueID: queueID, orderedIDs: [items[3].id, outsider.id, items[1].id, items[3].id])
        var positions: [UUID: Int] = [:]
        for item in try await repo.fetchAll() { positions[item.id] = item.queuePosition }
        #expect(positions[items[3].id] == 0)
        #expect(positions[items[1].id] == 1)
        #expect(positions[items[0].id] == 2)
        #expect(positions[items[2].id] == 3)
        #expect(positions[outsider.id] == 99)
    }

    @Test("Delete of a missing download is a no-op")
    func deleteMissing() async throws {
        try await repo.delete(id: UUID())
    }
}
