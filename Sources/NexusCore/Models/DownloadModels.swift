import Foundation

/// Kind of transfer a ``DownloadItem`` represents.
public enum DownloadKind: String, Codable, Sendable, CaseIterable, Hashable {
    case http      // HTTP and HTTPS (single or multi-connection)
    case ftp       // FTP (single connection, REST resume)
    case hls       // HLS (m3u8) media stream, segment list
    case dash      // MPEG-DASH (mpd) media stream
    case site      // Video/audio from a site page (YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn or any other site),
                   // downloaded by the separately installed site engine
}

/// Where a download request originated.
public enum DownloadSource: String, Codable, Sendable, Hashable {
    case manual, batch, browser, media, clipboard, urlScheme
}

/// Policy for an existing file at the destination path.
public enum FileConflictPolicy: String, Codable, Sendable, CaseIterable, Hashable {
    /// Append " (1)", " (2)", … to the file name (default, never destroys user data).
    case rename
    /// Overwrite the existing file. Only used when the user explicitly opts in.
    case overwrite
    /// Fail the download with ``NexusError/fileExists(_:)``.
    case fail
}

/// A single HTTP header persisted with a download (never contains cookies or credentials).
public struct HTTPHeader: Codable, Sendable, Hashable {
    public var name: String
    public var value: String
    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    /// Header names that must never be persisted in SQLite (stored in Keychain or dropped).
    public static let sensitiveNames: Set<String> = [
        "authorization", "cookie", "proxy-authorization", "set-cookie",
    ]
    public var isSensitive: Bool { Self.sensitiveNames.contains(name.lowercased()) }
}

/// Persistent record of a non-torrent download.
public struct DownloadItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var kind: DownloadKind
    public var source: DownloadSource
    /// URL the user requested.
    public var url: URL
    /// URL after redirects (validated).
    public var finalURL: URL?
    public var referrer: URL?
    public var fileName: String
    /// Absolute directory path where the completed file is placed.
    public var destinationDirectory: String
    public var categoryID: Int64?
    public var queueID: Int64?
    public var queuePosition: Int
    public var priority: DownloadPriority
    public var status: DownloadStatus
    /// Total size in bytes when known.
    public var totalBytes: Int64?
    public var downloadedBytes: Int64
    /// Maximum number of parallel connections for this download.
    public var maxConnections: Int
    /// `nil` = not yet probed.
    public var supportsRanges: Bool?
    public var etag: String?
    public var lastModified: String?
    public var mimeType: String?
    public var httpStatus: Int?
    public var errorMessage: String?
    /// Lowercase hex SHA-256 expected by the user (optional).
    public var expectedSHA256: String?
    /// Lowercase hex SHA-256 computed after completion.
    public var actualSHA256: String?
    /// Per-download speed limit in bytes/second (nil = unlimited).
    public var speedLimit: Int64?
    public var userAgent: String?
    /// Credentials for this download are stored in Keychain (account = id).
    public var hasCredentials: Bool
    /// Cookies for this download are stored in Keychain (account = id).
    public var hasCookies: Bool
    public var retryCount: Int
    /// For media downloads: JSON describing the selected stream variant.
    public var mediaVariantJSON: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var startedAt: Date?
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: DownloadKind = .http,
        source: DownloadSource = .manual,
        url: URL,
        finalURL: URL? = nil,
        referrer: URL? = nil,
        fileName: String,
        destinationDirectory: String,
        categoryID: Int64? = nil,
        queueID: Int64? = nil,
        queuePosition: Int = 0,
        priority: DownloadPriority = .normal,
        status: DownloadStatus = .created,
        totalBytes: Int64? = nil,
        downloadedBytes: Int64 = 0,
        maxConnections: Int = 8,
        supportsRanges: Bool? = nil,
        etag: String? = nil,
        lastModified: String? = nil,
        mimeType: String? = nil,
        httpStatus: Int? = nil,
        errorMessage: String? = nil,
        expectedSHA256: String? = nil,
        actualSHA256: String? = nil,
        speedLimit: Int64? = nil,
        userAgent: String? = nil,
        hasCredentials: Bool = false,
        hasCookies: Bool = false,
        retryCount: Int = 0,
        mediaVariantJSON: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        startedAt: Date? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.source = source
        self.url = url
        self.finalURL = finalURL
        self.referrer = referrer
        self.fileName = fileName
        self.destinationDirectory = destinationDirectory
        self.categoryID = categoryID
        self.queueID = queueID
        self.queuePosition = queuePosition
        self.priority = priority
        self.status = status
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.maxConnections = maxConnections
        self.supportsRanges = supportsRanges
        self.etag = etag
        self.lastModified = lastModified
        self.mimeType = mimeType
        self.httpStatus = httpStatus
        self.errorMessage = errorMessage
        self.expectedSHA256 = expectedSHA256
        self.actualSHA256 = actualSHA256
        self.speedLimit = speedLimit
        self.userAgent = userAgent
        self.hasCredentials = hasCredentials
        self.hasCookies = hasCookies
        self.retryCount = retryCount
        self.mediaVariantJSON = mediaVariantJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    /// Absolute URL of the completed file.
    public var destinationURL: URL {
        URL(fileURLWithPath: destinationDirectory, isDirectory: true).appendingPathComponent(fileName)
    }

    /// Fraction complete in 0...1, or nil when size unknown.
    public var fractionCompleted: Double? {
        guard let total = totalBytes, total > 0 else { return status == .completed ? 1 : nil }
        return min(1, max(0, Double(downloadedBytes) / Double(total)))
    }

    public var remainingBytes: Int64? {
        guard let total = totalBytes else { return nil }
        return max(0, total - downloadedBytes)
    }
}

/// Relative scheduling priority within a queue.
public enum DownloadPriority: Int, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case low = 0
    case normal = 1
    case high = 2

    public static func < (lhs: DownloadPriority, rhs: DownloadPriority) -> Bool { lhs.rawValue < rhs.rawValue }
    public var displayName: String {
        switch self {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        }
    }
}

/// Inclusive byte range `[start, end]`.
public struct ByteRange: Codable, Sendable, Hashable {
    public var start: Int64
    public var end: Int64
    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }
    public var length: Int64 { end - start + 1 }
    public var httpRangeHeaderValue: String { "bytes=\(start)-\(end)" }
}

/// Persisted state of one segment of a multi-connection download.
public struct DownloadSegment: Codable, Sendable, Hashable, Identifiable {
    public var downloadID: UUID
    /// Stable index within the download (not necessarily contiguous after dynamic splits).
    public var index: Int
    /// First byte offset (inclusive).
    public var start: Int64
    /// Last byte offset (inclusive).
    public var end: Int64
    /// Bytes written to disk for this segment, contiguous from `start`.
    public var downloaded: Int64

    public init(downloadID: UUID, index: Int, start: Int64, end: Int64, downloaded: Int64 = 0) {
        self.downloadID = downloadID
        self.index = index
        self.start = start
        self.end = end
        self.downloaded = downloaded
    }

    public var id: String { "\(downloadID.uuidString)-\(index)" }
    public var length: Int64 { end - start + 1 }
    public var nextOffset: Int64 { start + downloaded }
    public var remaining: Int64 { max(0, length - downloaded) }
    public var isComplete: Bool { downloaded >= length }
    public var range: ByteRange { ByteRange(start: start, end: end) }
    /// Range still to be fetched, or nil when complete.
    public var remainingRange: ByteRange? {
        isComplete ? nil : ByteRange(start: nextOffset, end: end)
    }
}

/// Parameters for creating a new download.
public struct NewDownloadRequest: Sendable, Hashable {
    public var url: URL
    public var kind: DownloadKind
    public var source: DownloadSource
    public var fileName: String?
    public var destinationDirectory: String?
    public var categoryID: Int64?
    public var queueID: Int64?
    public var priority: DownloadPriority
    public var maxConnections: Int?
    public var headers: [HTTPHeader]
    /// Raw `Cookie` header value; stored in Keychain only.
    public var cookies: String?
    public var username: String?
    /// Stored in Keychain only.
    public var password: String?
    public var referrer: URL?
    public var userAgent: String?
    public var expectedSHA256: String?
    public var speedLimit: Int64?
    /// Start immediately (subject to queue limits) instead of leaving in `.paused`.
    public var startImmediately: Bool
    /// Add even if a download with the same URL already exists.
    public var allowDuplicate: Bool
    public var mediaVariantJSON: String?

    public init(
        url: URL,
        kind: DownloadKind = .http,
        source: DownloadSource = .manual,
        fileName: String? = nil,
        destinationDirectory: String? = nil,
        categoryID: Int64? = nil,
        queueID: Int64? = nil,
        priority: DownloadPriority = .normal,
        maxConnections: Int? = nil,
        headers: [HTTPHeader] = [],
        cookies: String? = nil,
        username: String? = nil,
        password: String? = nil,
        referrer: URL? = nil,
        userAgent: String? = nil,
        expectedSHA256: String? = nil,
        speedLimit: Int64? = nil,
        startImmediately: Bool = true,
        allowDuplicate: Bool = false,
        mediaVariantJSON: String? = nil
    ) {
        self.url = url
        self.kind = kind
        self.source = source
        self.fileName = fileName
        self.destinationDirectory = destinationDirectory
        self.categoryID = categoryID
        self.queueID = queueID
        self.priority = priority
        self.maxConnections = maxConnections
        self.headers = headers
        self.cookies = cookies
        self.username = username
        self.password = password
        self.referrer = referrer
        self.userAgent = userAgent
        self.expectedSHA256 = expectedSHA256
        self.speedLimit = speedLimit
        self.startImmediately = startImmediately
        self.allowDuplicate = allowDuplicate
        self.mediaVariantJSON = mediaVariantJSON
    }
}

/// Live progress of one segment (UI/details only, not persisted at this frequency).
public struct SegmentProgress: Sendable, Hashable, Codable {
    public var index: Int
    public var start: Int64
    public var end: Int64
    public var downloaded: Int64
    public var isActive: Bool
    public init(index: Int, start: Int64, end: Int64, downloaded: Int64, isActive: Bool) {
        self.index = index
        self.start = start
        self.end = end
        self.downloaded = downloaded
        self.isActive = isActive
    }
}

/// Runtime snapshot emitted by the engine a few times per second for active downloads.
public struct DownloadProgressSnapshot: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var status: DownloadStatus
    public var downloadedBytes: Int64
    public var totalBytes: Int64?
    public var bytesPerSecond: Double
    /// Estimated seconds remaining, nil when unknown.
    public var eta: TimeInterval?
    public var activeConnections: Int
    public var segments: [SegmentProgress]

    public init(
        id: UUID, status: DownloadStatus, downloadedBytes: Int64, totalBytes: Int64?,
        bytesPerSecond: Double, eta: TimeInterval?, activeConnections: Int, segments: [SegmentProgress]
    ) {
        self.id = id
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.bytesPerSecond = bytesPerSecond
        self.eta = eta
        self.activeConnections = activeConnections
        self.segments = segments
    }
}

/// Batched progress persisted to SQLite (segments + aggregate counters).
public struct DownloadProgressUpdate: Sendable, Hashable {
    public var downloadID: UUID
    public var downloadedBytes: Int64
    public var segments: [DownloadSegment]
    public init(downloadID: UUID, downloadedBytes: Int64, segments: [DownloadSegment]) {
        self.downloadID = downloadID
        self.downloadedBytes = downloadedBytes
        self.segments = segments
    }
}

/// Events published by the download engine.
public enum DownloadEvent: Sendable {
    case added(DownloadItem)
    /// Metadata or status change (persisted state).
    case updated(DownloadItem)
    /// High-frequency progress for active downloads (throttled, ≤ 4 Hz).
    case progress([DownloadProgressSnapshot])
    case removed(UUID)
}

/// Result of probing a remote resource before downloading.
public struct RemoteResourceInfo: Sendable, Hashable {
    public var finalURL: URL
    public var statusCode: Int
    public var contentLength: Int64?
    public var acceptsRanges: Bool
    public var etag: String?
    public var lastModified: String?
    public var mimeType: String?
    public var suggestedFileName: String?

    public init(
        finalURL: URL, statusCode: Int, contentLength: Int64?, acceptsRanges: Bool,
        etag: String?, lastModified: String?, mimeType: String?, suggestedFileName: String?
    ) {
        self.finalURL = finalURL
        self.statusCode = statusCode
        self.contentLength = contentLength
        self.acceptsRanges = acceptsRanges
        self.etag = etag
        self.lastModified = lastModified
        self.mimeType = mimeType
        self.suggestedFileName = suggestedFileName
    }
}
