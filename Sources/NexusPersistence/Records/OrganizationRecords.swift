import Foundation
import GRDB
import NexusCore

/// `download_categories` row <-> ``DownloadCategory``.
struct CategoryRecord: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadCategories
    var category: DownloadCategory

    init(_ category: DownloadCategory) { self.category = category }

    init(row: Row) throws {
        let t = Self.databaseTableName
        category = DownloadCategory(
            id: try row.value("id"),
            name: try row.value("name"),
            symbolName: try row.value("symbol_name"),
            fileExtensions: try row.json([String].self, "file_extensions", table: t),
            directory: try row.value("directory"),
            isBuiltIn: try row.value("is_built_in"),
            sortOrder: try row.value("sort_order"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        // id 0 means "not yet inserted": let SQLite assign the row id.
        container["id"] = category.id == 0 ? nil : category.id
        container["name"] = category.name
        container["symbol_name"] = category.symbolName
        container["file_extensions"] = try DBValue.json(category.fileExtensions)
        container["directory"] = category.directory
        container["is_built_in"] = category.isBuiltIn
        container["sort_order"] = category.sortOrder
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        category.id = inserted.rowID
    }
}

/// `download_queue` row <-> ``DownloadQueueInfo``.
struct QueueRecord: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadQueue
    var queue: DownloadQueueInfo

    init(_ queue: DownloadQueueInfo) { self.queue = queue }

    init(row: Row) throws {
        queue = DownloadQueueInfo(
            id: try row.value("id"),
            name: try row.value("name"),
            maxConcurrent: try row.value("max_concurrent"),
            isDefault: try row.value("is_default"),
            isRunning: try row.value("is_running"),
            sortOrder: try row.value("sort_order"),
            createdAt: try row.date("created_at"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = queue.id == 0 ? nil : queue.id
        container["name"] = queue.name
        container["max_concurrent"] = queue.maxConcurrent
        container["is_default"] = queue.isDefault
        container["is_running"] = queue.isRunning
        container["sort_order"] = queue.sortOrder
        container["created_at"] = DBValue.date(queue.createdAt)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        queue.id = inserted.rowID
    }
}

/// `download_schedules` row <-> ``DownloadSchedule``.
struct ScheduleRecord: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadSchedules
    var schedule: DownloadSchedule

    init(_ schedule: DownloadSchedule) { self.schedule = schedule }

    init(row: Row) throws {
        let t = Self.databaseTableName
        schedule = DownloadSchedule(
            id: try row.value("id"),
            name: try row.value("name"),
            queueID: try row.value("queue_id"),
            isEnabled: try row.value("is_enabled"),
            startMinute: try row.value("start_minute"),
            stopMinute: try row.value("stop_minute"),
            weekdayMask: try row.value("weekday_mask"),
            oneShotDate: try row.optionalDate("one_shot_date"),
            postCompletionAction: try row.enumValue(PostCompletionAction.self, "post_completion_action", table: t),
            bandwidthLimit: try row.value("bandwidth_limit"),
            lastRunAt: try row.optionalDate("last_run_at"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = schedule.id == 0 ? nil : schedule.id
        container["name"] = schedule.name
        container["queue_id"] = schedule.queueID
        container["is_enabled"] = schedule.isEnabled
        container["start_minute"] = schedule.startMinute
        container["stop_minute"] = schedule.stopMinute
        container["weekday_mask"] = schedule.weekdayMask
        container["one_shot_date"] = DBValue.optionalDate(schedule.oneShotDate)
        container["post_completion_action"] = schedule.postCompletionAction.rawValue
        container["bandwidth_limit"] = schedule.bandwidthLimit
        container["last_run_at"] = DBValue.optionalDate(schedule.lastRunAt)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        schedule.id = inserted.rowID
    }
}

/// `download_history` row <-> ``HistoryEntry``.
struct HistoryRecord: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadHistory
    var entry: HistoryEntry

    init(_ entry: HistoryEntry) { self.entry = entry }

    init(row: Row) throws {
        let t = Self.databaseTableName
        entry = HistoryEntry(
            id: try row.value("id"),
            downloadID: try row.optionalUUID("download_id", table: t),
            torrentID: try row.optionalUUID("torrent_id", table: t),
            kind: try row.enumValue(HistoryEventKind.self, "kind", table: t),
            title: try row.value("title"),
            detail: try row.value("detail"),
            bytes: try row.value("bytes"),
            createdAt: try row.date("created_at"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = entry.id == 0 ? nil : entry.id
        container["download_id"] = entry.downloadID?.uuidString
        container["torrent_id"] = entry.torrentID?.uuidString
        container["kind"] = entry.kind.rawValue
        container["title"] = entry.title
        container["detail"] = entry.detail
        container["bytes"] = entry.bytes
        container["created_at"] = DBValue.date(entry.createdAt)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        entry.id = inserted.rowID
    }
}

/// `browser_integrations` row <-> ``BrowserIntegrationState``.
struct BrowserIntegrationRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.browserIntegrations
    var state: BrowserIntegrationState
    var updatedAt: Date

    init(_ state: BrowserIntegrationState, updatedAt: Date = Date()) {
        self.state = state
        self.updatedAt = updatedAt
    }

    init(row: Row) throws {
        let t = Self.databaseTableName
        state = BrowserIntegrationState(
            browser: try row.enumValue(BrowserKind.self, "browser", table: t),
            isEnabled: try row.value("is_enabled"),
            isHostInstalled: try row.value("is_host_installed"),
            extensionVersion: try row.value("extension_version"),
            lastSeenAt: try row.optionalDate("last_seen_at"))
        updatedAt = try row.date("updated_at")
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["browser"] = state.browser.rawValue
        container["is_enabled"] = state.isEnabled
        container["is_host_installed"] = state.isHostInstalled
        container["extension_version"] = state.extensionVersion
        container["last_seen_at"] = DBValue.optionalDate(state.lastSeenAt)
        container["updated_at"] = DBValue.date(updatedAt)
    }
}

/// `application_settings` row: one JSON document per settings section.
struct SettingRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.applicationSettings
    var key: String
    var value: String
    var updatedAt: Date

    init(key: String, value: String, updatedAt: Date = Date()) {
        self.key = key
        self.value = value
        self.updatedAt = updatedAt
    }

    init(row: Row) throws {
        key = try row.value("key")
        value = try row.value("value")
        updatedAt = try row.date("updated_at")
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["key"] = key
        container["value"] = value
        container["updated_at"] = DBValue.date(updatedAt)
    }
}
