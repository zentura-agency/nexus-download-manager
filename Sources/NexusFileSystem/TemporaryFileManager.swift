import Foundation
import NexusCore

/// Partial-file naming and temporary directories.
///
/// Partial files live next to their destination (`<dir>/<name>.nexuspart`), so finalizing is an
/// atomic same-volume rename. Private working directories (e.g. for HLS/DASH segments) live under
/// ``NexusCore/AppPaths/temporaryDirectory`` with mode `0700`.
public struct TemporaryFileManager: Sendable {
    public static let partialExtension = "nexuspart"

    public let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    // MARK: Partial files

    /// `<destination>.nexuspart` in the destination's directory.
    public static func partialURL(for destination: URL) -> URL {
        let dir = destination.deletingLastPathComponent()
        let name = destination.lastPathComponent
        let suffix = "." + partialExtension
        guard name.utf8.count + suffix.utf8.count > maxNameBytes else {
            return dir.appendingPathComponent(name + suffix)
        }
        // B36: a name already at the 255-byte limit leaves no room for ".nexuspart" (the file can't
        // be created). Shorten it and add a stable hash of the full name so partials stay unique.
        let tag = "~" + String(format: "%08x", fnv1a(name))
        var stem = name
        while stem.utf8.count + tag.utf8.count + suffix.utf8.count > maxNameBytes, !stem.isEmpty { stem.removeLast() }
        return dir.appendingPathComponent(stem + tag + suffix)
    }

    /// APFS/HFS+ limit for one path component, in UTF-8 bytes.
    static let maxNameBytes = 255

    private static func fnv1a(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811C9DC5
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 0x01000193 }
        return h
    }

    public static func isPartialFile(_ url: URL) -> Bool {
        url.pathExtension == partialExtension
    }

    /// Destination URL for a partial file (nil when `url` is not a partial).
    public static func destinationURL(forPartial url: URL) -> URL? {
        guard isPartialFile(url) else { return nil }
        return url.deletingPathExtension()
    }

    /// Deletes `.nexuspart` files directly inside `directories` that are not in `active`
    /// (partials still referenced by downloads) and were last modified more than `minimumAge`
    /// seconds ago. Symlinks and subdirectories are ignored. Returns the removed URLs.
    @discardableResult
    public static func removeOrphanedPartials(in directories: [URL], keeping active: Set<URL>,
                                              minimumAge: TimeInterval = 0, now: Date = Date()) -> [URL] {
        let fm = FileManager.default
        let keep = Set(active.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
        var removed: [URL] = []
        for dir in directories {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys:
                [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey], options: []) else { continue }
            for item in items where isPartialFile(item) {
                guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                                      .contentModificationDateKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                if keep.contains(item.standardizedFileURL.resolvingSymlinksInPath().path) { continue }
                if let modified = values.contentModificationDate, now.timeIntervalSince(modified) < minimumAge { continue }
                do {
                    try fm.removeItem(at: item)
                    removed.append(item)
                } catch {
                    NexusLog.filesystem.error("Cannot remove orphaned partial: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return removed
    }

    // MARK: Private temporary directories

    /// Creates a new owner-only directory under the application temp directory.
    public func makePrivateDirectory(prefix: String = "work") throws -> URL {
        let root = paths.temporaryDirectory
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let safePrefix = FilenameSanitizer.sanitize(prefix, fallback: "work")
            let dir = root.appendingPathComponent("\(safePrefix)-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return dir
        } catch {
            throw NexusError.fileSystem("Cannot create temporary directory: \(error.localizedDescription)")
        }
    }

    /// Removes a directory created by ``makePrivateDirectory(prefix:)``. Refuses paths outside the
    /// application temp directory.
    public func removePrivateDirectory(_ url: URL) throws {
        let root = paths.temporaryDirectory
        try PathSafety.ensure(url, isWithin: root)
        guard url.standardizedFileURL.path != root.standardizedFileURL.path else {
            throw NexusError.invalidArgument("refusing to remove the temporary root")
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw NexusError.fileSystem("Cannot remove \(url.path): \(error.localizedDescription)")
        }
    }

    /// Removes entries of the application temp directory older than `age` seconds
    /// (left behind by crashes). Returns the removed URLs.
    @discardableResult
    public func purgeStaleTemporaryItems(olderThan age: TimeInterval, now: Date = Date()) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: paths.temporaryDirectory,
                                                      includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var removed: [URL] = []
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let m = modified, now.timeIntervalSince(m) >= age else { continue }
            if (try? fm.removeItem(at: item)) != nil { removed.append(item) }
        }
        return removed
    }
}
