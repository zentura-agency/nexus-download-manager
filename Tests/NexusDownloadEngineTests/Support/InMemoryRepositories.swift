import Foundation
import NexusCore

// In-memory repositories used only by the engine tests (the SQLite implementations are tested
// separately in NexusPersistenceTests).

actor InMemoryDownloadRepository: DownloadRepository {
    private var items: [UUID: DownloadItem] = [:]
    private var segments: [UUID: [DownloadSegment]] = [:]
    private var headers: [UUID: [HTTPHeader]] = [:]
    private(set) var progressWrites = 0

    func insert(_ item: DownloadItem) async throws {
        guard items[item.id] == nil else { throw NexusError.duplicate(item.id.uuidString) }
        items[item.id] = item
    }
    func update(_ item: DownloadItem) async throws {
        guard items[item.id] != nil else { throw NexusError.notFound(item.id.uuidString) }
        items[item.id] = item
    }
    func fetch(id: UUID) async throws -> DownloadItem? { items[id] }
    func fetchAll() async throws -> [DownloadItem] { items.values.sorted { $0.createdAt < $1.createdAt } }
    func fetch(statuses: Set<DownloadStatus>) async throws -> [DownloadItem] {
        items.values.filter { statuses.contains($0.status) }
    }
    func findByURL(_ url: URL) async throws -> DownloadItem? {
        items.values.filter { $0.url == url && $0.status != .cancelled }.max { $0.createdAt < $1.createdAt }
    }
    func delete(id: UUID) async throws {
        items[id] = nil
        segments[id] = nil
        headers[id] = nil
    }
    func replaceSegments(_ s: [DownloadSegment], for downloadID: UUID) async throws { segments[downloadID] = s }
    func fetchSegments(for downloadID: UUID) async throws -> [DownloadSegment] { segments[downloadID] ?? [] }
    func saveProgress(_ updates: [DownloadProgressUpdate]) async throws {
        progressWrites += 1
        for u in updates {
            items[u.downloadID]?.downloadedBytes = u.downloadedBytes
            segments[u.downloadID] = u.segments
        }
    }
    func replaceHeaders(_ h: [HTTPHeader], for downloadID: UUID) async throws { headers[downloadID] = h }
    func fetchHeaders(for downloadID: UUID) async throws -> [HTTPHeader] { headers[downloadID] ?? [] }
    func reorder(queueID: Int64, orderedIDs: [UUID]) async throws {
        for (i, id) in orderedIDs.enumerated() where items[id]?.queueID == queueID { items[id]?.queuePosition = i }
    }
}

actor InMemoryQueueRepository: QueueRepository {
    private var queues: [Int64: DownloadQueueInfo]
    private var nextID: Int64 = 2
    init(maxConcurrent: Int = 4) {
        queues = [1: DownloadQueueInfo(id: 1, name: "Main Queue", maxConcurrent: maxConcurrent, isDefault: true)]
    }
    func fetchAll() async throws -> [DownloadQueueInfo] { queues.values.sorted { $0.id < $1.id } }
    func fetchDefault() async throws -> DownloadQueueInfo {
        guard let q = queues.values.first(where: \.isDefault) else { throw NexusError.notFound("default queue") }
        return q
    }
    func save(_ queue: DownloadQueueInfo) async throws -> DownloadQueueInfo {
        var q = queue
        if q.id == 0 { q.id = nextID; nextID += 1 }
        queues[q.id] = q
        return q
    }
    func delete(id: Int64) async throws { queues[id] = nil }
}

actor InMemoryHistoryRepository: HistoryRepository {
    private(set) var entries: [HistoryEntry] = []
    func append(_ entry: HistoryEntry) async throws { entries.append(entry) }
    func fetchRecent(limit: Int) async throws -> [HistoryEntry] { Array(entries.suffix(limit).reversed()) }
    func fetch(downloadID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.downloadID == downloadID } }
    func fetch(torrentID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.torrentID == torrentID } }
    func purge(olderThan date: Date) async throws { entries.removeAll { $0.createdAt < date } }
    func clear() async throws { entries.removeAll() }
    func delete(ids: [Int64]) async throws { entries.removeAll { ids.contains($0.id) } }
    func completionStats() async throws -> (count: Int, bytes: Int64) {
        let done = entries.filter { $0.kind == .completed }
        return (done.count, done.reduce(0) { $0 + ($1.bytes ?? 0) })
    }
    func dailyCompletedBytes(days: Int) async throws -> [(day: Date, bytes: Int64)] { [] }
}

struct StaticCategoryRepository: CategoryRepository {
    func fetchAll() async throws -> [DownloadCategory] { CategoryClassifier.builtIn }
    func save(_ category: DownloadCategory) async throws -> DownloadCategory { category }
    func delete(id: Int64) async throws {}
}

actor InMemoryScheduleRepository: ScheduleRepository {
    private var schedules: [Int64: DownloadSchedule] = [:]
    func fetchAll() async throws -> [DownloadSchedule] { schedules.values.sorted { $0.id < $1.id } }
    func save(_ schedule: DownloadSchedule) async throws -> DownloadSchedule {
        schedules[schedule.id] = schedule
        return schedule
    }
    func delete(id: Int64) async throws { schedules[id] = nil }
}
