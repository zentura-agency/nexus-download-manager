import Foundation

/// One download progress line (`NXP|…`, see ``YtDlpArgumentBuilder/progressTemplate``).
public struct SiteDownloadProgress: Sendable, Hashable {
    public var formatID: String?
    /// "downloading", "finished", "error".
    public var status: String?
    public var downloadedBytes: Int64?
    public var totalBytes: Int64?
    public var totalBytesEstimate: Int64?
    public var speed: Double?
    public var eta: Double?
    public var fragmentIndex: Int?
    public var fragmentCount: Int?

    public init(formatID: String? = nil, status: String? = nil, downloadedBytes: Int64? = nil, totalBytes: Int64? = nil,
                totalBytesEstimate: Int64? = nil, speed: Double? = nil, eta: Double? = nil, fragmentIndex: Int? = nil,
                fragmentCount: Int? = nil) {
        self.formatID = formatID
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.totalBytesEstimate = totalBytesEstimate
        self.speed = speed
        self.eta = eta
        self.fragmentIndex = fragmentIndex
        self.fragmentCount = fragmentCount
    }
}

/// A machine-readable stdout line from the engine.
public enum SiteEngineLine: Sendable, Hashable {
    case progress(SiteDownloadProgress)
    /// Post-processing (merge, audio extraction, fixups): status and processor name.
    case postprocess(status: String?, processor: String?)
    /// Final file path after all moves (`NXF|<json string>`).
    case finalPath(String)
}

/// Parses `NXP|`, `NXPP|` and `NXF|` lines; every other stdout line is ignored (nil).
/// `NA` and empty fields are nil. Lines longer than 64 KiB are rejected.
public enum ProgressLineParser {
    public static let maxLineBytes = 64 << 10

    public static func parse(_ line: String) -> SiteEngineLine? {
        guard line.utf8.count <= maxLineBytes else { return nil }
        if line.hasPrefix("NXP|") {
            let fields = line.dropFirst(4).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 9 else { return nil }
            return .progress(SiteDownloadProgress(
                formatID: text(fields[0]), status: text(fields[1]),
                downloadedBytes: bytes(fields[2]), totalBytes: bytes(fields[3]), totalBytesEstimate: bytes(fields[4]),
                speed: number(fields[5]), eta: number(fields[6]),
                fragmentIndex: bytes(fields[7]).map { Int(clamping: $0) },
                fragmentCount: bytes(fields[8]).map { Int(clamping: $0) }))
        }
        if line.hasPrefix("NXPP|") {
            let fields = line.dropFirst(5).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 2 else { return nil }
            return .postprocess(status: text(fields[0]), processor: text(fields[1]))
        }
        if line.hasPrefix("NXF|") {
            let json = Data(line.dropFirst(4).utf8)
            guard let path = try? JSONDecoder().decode(String.self, from: json), !path.isEmpty,
                  !path.contains("\u{0}") else { return nil }
            return .finalPath(path)
        }
        return nil
    }

    static func text(_ field: String) -> String? {
        let t = field.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t == "NA" || t == "None" ? nil : t
    }

    static func number(_ field: String) -> Double? {
        guard let t = text(field), let value = Double(t), value.isFinite, value >= 0 else { return nil }
        return value
    }

    static func bytes(_ field: String) -> Int64? {
        guard let value = number(field), value < 9.0e18 else { return nil }
        return Int64(value)
    }
}

/// Turns per-format progress into overall `(done, total)` for the engine.
///
/// done = sum of each format's largest downloaded count; total = sum of each format's best known
/// size (`total_bytes`, else `total_bytes_estimate`), never below the picker's estimate while
/// formats are still missing.
public struct SiteProgressAggregator: Sendable {
    private var downloaded: [String: Int64] = [:]
    private var totals: [String: Int64] = [:]
    private var order: [String] = []
    /// Number of separate files the selection downloads (2 for video + audio, else 1).
    public let expectedFormats: Int
    /// Size estimate from the picker (sum of the selected formats).
    public let estimatedTotal: Int64?

    public init(expectedFormats: Int, estimatedTotal: Int64?) {
        self.expectedFormats = max(1, expectedFormats)
        self.estimatedTotal = estimatedTotal
    }

    public mutating func update(_ progress: SiteDownloadProgress) {
        let key = progress.formatID ?? "_"
        if downloaded[key] == nil {
            order.append(key)
            downloaded[key] = 0
        }
        if let d = progress.downloadedBytes { downloaded[key] = max(downloaded[key] ?? 0, d) }
        if let t = progress.totalBytes ?? progress.totalBytesEstimate, t > 0 { totals[key] = t }
        // A track finished in an earlier run (resume after pause): yt-dlp reports it as
        // "finished" with its size but no downloaded bytes. It counts as fully downloaded.
        if progress.status == "finished", progress.downloadedBytes == nil, let t = progress.totalBytes, t > 0 {
            downloaded[key] = max(downloaded[key] ?? 0, t)
        }
        if progress.status == "finished", let d = downloaded[key], d > 0, progress.totalBytes == nil {
            totals[key] = d
        }
    }

    public var done: Int64 { downloaded.values.reduce(0, +) }

    public var total: Int64? {
        let known = totals.values.reduce(0, +)
        let allKnown = order.count >= expectedFormats && order.allSatisfy { totals[$0] != nil }
        if allKnown { return max(known, done) }
        if let estimatedTotal { return max(estimatedTotal, known, done) }
        return nil
    }
}
