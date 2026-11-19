import Foundation
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("Performance smoke tests", .serialized)
struct PerformanceTests {
    @Test("Insert 1000 downloads and saveProgress 1000 updates, each well under 2 s")
    func insertAndProgress() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.open(at: dir.file("perf.sqlite"))
        let repo = GRDBDownloadRepository(database: db)
        let queueID = try await GRDBQueueRepository(database: db).fetchDefault().id
        let items = (0..<1000).map { Fixtures.minimalDownload(status: .downloading, queueID: queueID, position: $0) }

        let insertStart = MonotonicClock.now()
        for item in items { try await repo.insert(item) }
        let insertSeconds = MonotonicClock.now() - insertStart

        let updates = items.map { item in
            DownloadProgressUpdate(downloadID: item.id, downloadedBytes: 4096, segments: (0..<4).map {
                DownloadSegment(downloadID: item.id, index: $0, start: Int64($0) * 1024, end: Int64($0) * 1024 + 1023, downloaded: 1024)
            })
        }
        let progressStart = MonotonicClock.now()
        try await repo.saveProgress(updates)
        let progressSeconds = MonotonicClock.now() - progressStart

        print(String(format: "[perf] insert 1000 downloads: %.3f s; saveProgress 1000 updates (4000 segments): %.3f s",
                     insertSeconds, progressSeconds))
        #expect(insertSeconds < 2)
        #expect(progressSeconds < 2)
        let sample = try #require(items.randomElement())
        #expect(try await repo.fetch(id: sample.id)?.downloadedBytes == 4096)
        #expect(try await repo.fetchSegments(for: sample.id).count == 4)
    }

    @Test("PersistenceBenchmark.run reports timings and cleans up")
    func benchmark() async throws {
        let result = try await PersistenceBenchmark.run(rows: 300)
        print(String(format: "[perf] PersistenceBenchmark rows=300 insert=%.3f s progress=%.3f s",
                     result.insertSeconds, result.progressSeconds))
        #expect(result.insertSeconds > 0 && result.insertSeconds < 2)
        #expect(result.progressSeconds > 0 && result.progressSeconds < 2)
        await #expect(throws: NexusError.self) { _ = try await PersistenceBenchmark.run(rows: 0) }
    }
}
