import Foundation
import NexusCore

/// File operations on completed and partial downloads. All methods run their blocking work off
/// the main thread and the cooperative pool.
///
/// Placement never silently destroys data: unless the policy is `.overwrite`, files are moved
/// with `renamex_np(RENAME_EXCL)`, which fails atomically instead of replacing an existing file
/// (no check-then-rename race).
public struct FileManagerService: Sendable {
    public init() {}

    /// Completes a download: `F_FULLFSYNC`s the partial file, then atomically renames it to
    /// `destination` honoring `policy`. Returns the final URL (may differ for `.rename`).
    public func finalize(partial: URL, to destination: URL, policy: FileConflictPolicy) async throws -> URL {
        try await BlockingIO.run { _ in
            let fd = open(partial.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw POSIX.error("open", path: partial.path) }
            let synced = POSIX.sync(fd, full: true)
            close(fd)
            guard synced else { throw POSIX.error("fsync", path: partial.path) }
            let final = try Self.place(partial, at: destination, policy: policy)
            POSIX.syncDirectory(final.deletingLastPathComponent())
            return final
        }
    }

    /// Moves a completed file into `directory` (copy + remove across volumes).
    public func move(_ file: URL, toDirectory directory: URL, policy: FileConflictPolicy) async throws -> URL {
        try await BlockingIO.run { flag in
            try flag.check()
            let dir = try PathSafety.validateDestinationDirectory(directory.path)
            return try Self.place(file, at: dir.appendingPathComponent(file.lastPathComponent), policy: policy)
        }
    }

    /// Renames a file within its directory. `newName` must be a single, safe path component.
    public func rename(_ file: URL, to newName: String, policy: FileConflictPolicy) async throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = FilenameSanitizer.sanitize(trimmed, fallback: "")
        guard !sanitized.isEmpty, !trimmed.contains("/"), !trimmed.contains("\0") else {
            throw NexusError.invalidArgument("invalid file name")
        }
        if sanitized == file.lastPathComponent { return file }
        return try await BlockingIO.run { _ in
            try Self.place(file, at: file.deletingLastPathComponent().appendingPathComponent(sanitized), policy: policy)
        }
    }

    /// Deletes a file or directory, preferring the Trash. Missing items are ignored.
    public func delete(_ url: URL, preferTrash: Bool = true) async throws {
        try await BlockingIO.run { _ in
            var st = stat()
            guard lstat(url.path, &st) == 0 else {
                if errno == ENOENT { return }
                throw POSIX.error("stat", path: url.path)
            }
            let fm = FileManager.default
            if preferTrash {
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    return
                } catch {
                    NexusLog.filesystem.info("Trash unavailable, deleting permanently: \(error.localizedDescription, privacy: .public)")
                }
            }
            do {
                try fm.removeItem(at: url)
            } catch {
                throw NexusError.fileSystem("Cannot delete \(url.path): \(error.localizedDescription)")
            }
        }
    }

    // MARK: Placement

    /// Moves `source` to `destination` (or a renamed sibling) according to `policy`.
    static func place(_ source: URL, at destination: URL, policy: FileConflictPolicy) throws -> URL {
        let directory = destination.deletingLastPathComponent()
        let name = destination.lastPathComponent
        switch policy {
        case .overwrite:
            return try move(source, to: destination, exclusive: false)
        case .fail:
            return try move(source, to: destination, exclusive: true)
        case .rename:
            var attempted = Set<String>()
            for _ in 0..<64 {
                let candidate = FilenameSanitizer.uniqueName(name) { n in
                    attempted.contains(n) || Self.exists(directory.appendingPathComponent(n))
                }
                attempted.insert(candidate)
                do {
                    return try move(source, to: directory.appendingPathComponent(candidate), exclusive: true)
                } catch NexusError.fileExists {
                    continue // lost a race; try the next name
                }
            }
            throw NexusError.fileExists(destination.path)
        }
    }

    /// rename(2)/renamex_np, falling back to copy+remove across volumes.
    private static func move(_ source: URL, to destination: URL, exclusive: Bool) throws -> URL {
        let flags: UInt32 = exclusive ? UInt32(RENAME_EXCL) : 0
        if renamex_np(source.path, destination.path, flags) == 0 { return destination }
        let code = errno
        if code == EEXIST { throw NexusError.fileExists(destination.path) }
        guard code == EXDEV else { throw POSIX.error("rename", path: destination.path, code: code) }
        return try copyAcrossVolumes(source, to: destination, exclusive: exclusive)
    }

    private static func copyAcrossVolumes(_ source: URL, to destination: URL, exclusive: Bool) throws -> URL {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).nexusmove")
        do {
            try fm.copyItem(at: source, to: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw NexusError.fileSystem("Cannot copy to \(destination.path): \(error.localizedDescription)")
        }
        let fd = open(staging.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd >= 0 {
            _ = POSIX.sync(fd, full: true)
            close(fd)
        }
        let flags: UInt32 = exclusive ? UInt32(RENAME_EXCL) : 0
        guard renamex_np(staging.path, destination.path, flags) == 0 else {
            let code = errno
            try? fm.removeItem(at: staging)
            if code == EEXIST { throw NexusError.fileExists(destination.path) }
            throw POSIX.error("rename", path: destination.path, code: code)
        }
        do {
            try fm.removeItem(at: source)
        } catch {
            NexusLog.filesystem.error("Moved file but could not remove the source: \(error.localizedDescription, privacy: .public)")
        }
        return destination
    }

    private static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }
}
