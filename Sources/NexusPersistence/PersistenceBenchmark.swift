import Foundation
import NexusCore

/// Measures persistence throughput on a temporary file database (used by `nexus-bench`).
///
/// The database lives in a fresh directory under the system temporary directory and is
/// deleted afterwards; the user's real application data is never touched.
public enum PersistenceBenchmark {
    /// Segments written per download during the progress phase.
    public static let segmentsPerDownload = 4

    /// Inserts `rows` downloads one by one (one transaction each, as the engine does),
    /// then persists one progress update per download (with ``segmentsPerDownload``
    /// segments each) in a single `saveProgress` batch.
    ///
    /// - Returns: Wall-clock seconds of the insert phase and of the progress batch.
    public static func run(rows: Int) async throws -> (insertSeconds: Double, progressSeconds: Double) {
        guard rows > 0 else { throw NexusError.invalidArgument("rows must be positive") }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexus-bench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let database = try DatabaseManager.open(at: directory.appendingPathComponent("bench.sqlite"))
        let repository = GRDBDownloadRepository(database: database)
        let queueID = try await GRDBQueueRepository(database: database).fetchDefault().id
        let segmentSize: Int64 = 1 << 20
        let total = segmentSize * Int64(segmentsPerDownload)

        var items: [DownloadItem] = []
        items.reserveCapacity(rows)
        for index in 0..<rows {
            guard let url = URL(string: "https://bench.invalid/files/\(index).bin") else {
                throw NexusError.invalidURL("benchmark URL \(index)")
            }
            items.append(DownloadItem(url: url, fileName: "\(index).bin", destinationDirectory: directory.path,
                                      categoryID: CategoryClassifier.othersID, queueID: queueID,
                                      queuePosition: index, status: .downloading, totalBytes: total))
        }

        let insertStart = MonotonicClock.now()
        for item in items {
            try Task.checkCancellation()
            try await repository.insert(item)
        }
        let insertSeconds = MonotonicClock.now() - insertStart

        let updates = items.map { item -> DownloadProgressUpdate in
            let segments = (0..<segmentsPerDownload).map { s -> DownloadSegment in
                let start = Int64(s) * segmentSize
                return DownloadSegment(downloadID: item.id, index: s, start: start,
                                       end: start + segmentSize - 1, downloaded: segmentSize / 2)
            }
            return DownloadProgressUpdate(downloadID: item.id, downloadedBytes: total / 2, segments: segments)
        }
        try Task.checkCancellation()
        let progressStart = MonotonicClock.now()
        try await repository.saveProgress(updates)
        let progressSeconds = MonotonicClock.now() - progressStart

        NexusLog.database.info("Benchmark rows=\(rows) insert=\(insertSeconds)s progress=\(progressSeconds)s")
        return (insertSeconds, progressSeconds)
    }
}
