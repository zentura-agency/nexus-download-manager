import Foundation
import NexusCore

/// Safety limits for ZIP extraction.
public struct ZipExtractionLimits: Sendable, Hashable {
    public var maxEntries: Int
    /// Upper bound for the sum of all (declared and actual) uncompressed sizes.
    public var maxTotalUncompressedBytes: Int64
    /// Maximum uncompressed:compressed ratio per entry.
    public var maxCompressionRatio: Double

    public init(maxEntries: Int = 100_000, maxTotalUncompressedBytes: Int64 = 20 << 30,
                maxCompressionRatio: Double = 1000) {
        self.maxEntries = max(1, maxEntries)
        self.maxTotalUncompressedBytes = max(0, maxTotalUncompressedBytes)
        self.maxCompressionRatio = max(1, maxCompressionRatio)
    }

    public static let `default` = ZipExtractionLimits()
}

/// Pure-Swift ZIP extractor (stored and DEFLATE entries, ZIP64) hardened against hostile archives.
///
/// Before anything is written, every entry is validated: names must pass
/// ``NexusCore/PathSafety`` (no absolute paths, `..`, NUL bytes or backslash traversal), symlink
/// and special-file entries are refused, encrypted entries are refused, and the entry count,
/// total uncompressed size and per-entry compression ratio are bounded (``ZipExtractionLimits``).
/// During extraction, decoded output is capped at each entry's declared size, CRC-32 is verified,
/// and files are created with `openat(O_NOFOLLOW | O_EXCL)` below directory descriptors so
/// existing symlinks are never followed. Permissions are normalized to `0644`/`0755`.
///
/// Existing regular files with the same name in `directory` are replaced. On any error,
/// everything created by the failed extraction is removed.
public struct ZipExtractor: ArchiveExtracting {
    public let limits: ZipExtractionLimits

    public init(limits: ZipExtractionLimits = .default) {
        self.limits = limits
    }

    /// Extracts `archive` into `directory` (created if missing) and returns the extracted file URLs
    /// in archive order. Runs off the main thread; cancellable between chunks.
    public func extractZip(_ archive: URL, to directory: URL) async throws -> [URL] {
        let limits = self.limits
        return try await BlockingIO.run { flag in
            try Self.extract(archive, to: directory, limits: limits, cancellation: flag)
        }
    }

    // MARK: Implementation

    struct PlannedEntry {
        var entry: ZipEntry
        var components: [String]
    }

    static func extract(_ archive: URL, to directory: URL, limits: ZipExtractionLimits,
                        cancellation: CancellationFlag) throws -> [URL] {
        let file = try ZipFileHandle(url: archive)
        let entries: [ZipEntry]
        do {
            entries = try ZipArchiveReader(file: file, maxEntries: limits.maxEntries).entries()
        } catch let e as ZipFormatError {
            throw e.nexusError
        }
        let plan = try validate(entries, limits: limits)
        let tree = try SecureExtractionTree(root: directory)
        do {
            var extracted: [URL] = []
            for item in plan {
                try cancellation.check()
                if item.entry.isDirectory {
                    try tree.createDirectory(item.components)
                    continue
                }
                extracted.append(try write(item, from: file, into: tree, cancellation: cancellation))
            }
            NexusLog.filesystem.info("Extracted \(extracted.count) files from ZIP archive")
            return extracted
        } catch {
            tree.rollback()
            if let e = error as? ZipFormatError { throw e.nexusError }
            throw error
        }
    }

    /// Checks every entry before extraction starts.
    static func validate(_ entries: [ZipEntry], limits: ZipExtractionLimits) throws -> [PlannedEntry] {
        var total: UInt64 = 0
        var plan: [PlannedEntry] = []
        plan.reserveCapacity(entries.count)
        for entry in entries {
            if entry.nameHasNUL { throw NexusError.pathTraversal("NUL byte in ZIP entry name") }
            let components = try PathSafety.validatedComponents(of: entry.name)
            if entry.isSymlink { throw NexusError.unsupported("ZIP entry \(entry.name) is a symbolic link") }
            if entry.isSpecialFile { throw NexusError.unsupported("ZIP entry \(entry.name) is not a regular file") }
            if entry.isEncrypted { throw NexusError.unsupported("encrypted ZIP entries are not supported") }
            guard entry.method == ZipEntry.methodStored || entry.method == ZipEntry.methodDeflate else {
                throw NexusError.unsupported("ZIP compression method \(entry.method)")
            }
            if entry.method == ZipEntry.methodStored, entry.compressedSize != entry.uncompressedSize {
                throw NexusError.fileSystem("Invalid ZIP archive: stored entry size mismatch")
            }
            if entry.uncompressedSize > 0 {
                let ratio = Double(entry.uncompressedSize) / Double(max(1, entry.compressedSize))
                if entry.compressedSize == 0 || ratio > limits.maxCompressionRatio {
                    throw NexusError.unsupported("ZIP entry \(entry.name) exceeds the compression ratio limit")
                }
            }
            let (sum, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, sum <= UInt64(limits.maxTotalUncompressedBytes) else {
                throw NexusError.unsupported("ZIP archive exceeds the uncompressed size limit")
            }
            total = sum
            plan.append(PlannedEntry(entry: entry, components: components))
        }
        return plan
    }

    private static func write(_ item: PlannedEntry, from file: ZipFileHandle, into tree: SecureExtractionTree,
                              cancellation: CancellationFlag) throws -> URL {
        let entry = item.entry
        let (fd, url) = try tree.createFile(item.components, permissions: entry.extractedPermissions)
        defer { close(fd) }
        let (written, crc) = try ZipInflater.extract(entry, from: file, to: fd, outputPath: url.path,
                                                     outputLimit: entry.uncompressedSize, cancellation: cancellation)
        guard written == entry.uncompressedSize else {
            throw NexusError.sizeMismatch(expected: Int64(entry.uncompressedSize), actual: Int64(written))
        }
        guard crc == entry.crc32 else {
            throw NexusError.checksumMismatch(expected: String(format: "%08x", entry.crc32),
                                              actual: String(format: "%08x", crc))
        }
        return url
    }
}
