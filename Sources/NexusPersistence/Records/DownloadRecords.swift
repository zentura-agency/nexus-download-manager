import Foundation
import GRDB
import NexusCore

/// `downloads` row <-> ``DownloadItem``.
struct DownloadRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloads
    var item: DownloadItem

    init(_ item: DownloadItem) { self.item = item }

    init(row: Row) throws {
        let t = Self.databaseTableName
        item = DownloadItem(
            id: try row.uuid("id", table: t),
            kind: try row.enumValue(DownloadKind.self, "kind", table: t),
            source: try row.enumValue(DownloadSource.self, "source", table: t),
            url: try row.url("url", table: t),
            finalURL: try row.optionalURL("final_url", table: t),
            referrer: try row.optionalURL("referrer", table: t),
            fileName: try row.value("file_name"),
            destinationDirectory: try row.value("destination_directory"),
            categoryID: try row.value("category_id"),
            queueID: try row.value("queue_id"),
            queuePosition: try row.value("queue_position"),
            priority: try row.enumValue(DownloadPriority.self, "priority", table: t),
            status: try row.enumValue(DownloadStatus.self, "status", table: t),
            totalBytes: try row.value("total_bytes"),
            downloadedBytes: try row.value("downloaded_bytes"),
            maxConnections: try row.value("max_connections"),
            supportsRanges: try row.value("supports_ranges"),
            etag: try row.value("etag"),
            lastModified: try row.value("last_modified"),
            mimeType: try row.value("mime_type"),
            httpStatus: try row.value("http_status"),
            errorMessage: try row.value("error_message"),
            expectedSHA256: try row.value("expected_sha256"),
            actualSHA256: try row.value("actual_sha256"),
            speedLimit: try row.value("speed_limit"),
            userAgent: try row.value("user_agent"),
            hasCredentials: try row.value("has_credentials"),
            hasCookies: try row.value("has_cookies"),
            retryCount: try row.value("retry_count"),
            mediaVariantJSON: try row.value("media_variant_json"),
            createdAt: try row.date("created_at"),
            updatedAt: try row.date("updated_at"),
            startedAt: try row.optionalDate("started_at"),
            completedAt: try row.optionalDate("completed_at")
        )
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = item.id.uuidString
        container["kind"] = item.kind.rawValue
        container["source"] = item.source.rawValue
        container["url"] = item.url.absoluteString
        container["final_url"] = item.finalURL?.absoluteString
        container["referrer"] = item.referrer?.absoluteString
        container["file_name"] = item.fileName
        container["destination_directory"] = item.destinationDirectory
        container["category_id"] = item.categoryID
        container["queue_id"] = item.queueID
        container["queue_position"] = item.queuePosition
        container["priority"] = item.priority.rawValue
        container["status"] = item.status.rawValue
        container["total_bytes"] = item.totalBytes
        container["downloaded_bytes"] = item.downloadedBytes
        container["max_connections"] = item.maxConnections
        container["supports_ranges"] = item.supportsRanges
        container["etag"] = item.etag
        container["last_modified"] = item.lastModified
        container["mime_type"] = item.mimeType
        container["http_status"] = item.httpStatus
        container["error_message"] = item.errorMessage
        container["expected_sha256"] = item.expectedSHA256
        container["actual_sha256"] = item.actualSHA256
        container["speed_limit"] = item.speedLimit
        container["user_agent"] = item.userAgent
        container["has_credentials"] = item.hasCredentials
        container["has_cookies"] = item.hasCookies
        container["retry_count"] = item.retryCount
        container["media_variant_json"] = item.mediaVariantJSON
        container["created_at"] = DBValue.date(item.createdAt)
        container["updated_at"] = DBValue.date(item.updatedAt)
        container["started_at"] = DBValue.optionalDate(item.startedAt)
        container["completed_at"] = DBValue.optionalDate(item.completedAt)
    }
}

/// `download_segments` row <-> ``DownloadSegment``.
struct DownloadSegmentRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadSegments
    var segment: DownloadSegment

    init(_ segment: DownloadSegment) { self.segment = segment }

    init(row: Row) throws {
        segment = DownloadSegment(
            downloadID: try row.uuid("download_id", table: Self.databaseTableName),
            index: try row.value("segment_index"),
            start: try row.value("start_offset"),
            end: try row.value("end_offset"),
            downloaded: try row.value("downloaded"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["download_id"] = segment.downloadID.uuidString
        container["segment_index"] = segment.index
        container["start_offset"] = segment.start
        container["end_offset"] = segment.end
        container["downloaded"] = segment.downloaded
    }
}

/// `download_headers` row <-> ``HTTPHeader`` (ordered by `position`).
struct DownloadHeaderRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.downloadHeaders
    var downloadID: UUID
    var position: Int
    var header: HTTPHeader

    init(downloadID: UUID, position: Int, header: HTTPHeader) {
        self.downloadID = downloadID
        self.position = position
        self.header = header
    }

    init(row: Row) throws {
        downloadID = try row.uuid("download_id", table: Self.databaseTableName)
        position = try row.value("position")
        header = HTTPHeader(name: try row.value("name"), value: try row.value("value"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["download_id"] = downloadID.uuidString
        container["position"] = position
        container["name"] = header.name
        container["value"] = header.value
    }
}
