import Foundation
import NexusCore

/// Decides where a download is stored: destination directory, final file name (conflict policy)
/// and free-space checks.
public struct DownloadLocationManager: Sendable {
    /// Returns the free bytes for "important" usage on the volume containing a directory.
    public typealias CapacityProvider = @Sendable (URL) throws -> Int64?

    private let capacityProvider: CapacityProvider

    /// - Parameter capacityProvider: injectable for tests; defaults to
    ///   `volumeAvailableCapacityForImportantUsage` (falling back to `volumeAvailableCapacity`).
    public init(capacityProvider: CapacityProvider? = nil) {
        self.capacityProvider = capacityProvider ?? DownloadLocationManager.systemCapacity
    }

    // MARK: Directories

    /// The configured default directory (`~/Downloads` when empty).
    public func defaultDirectoryPath(settings: GeneralSettings) -> String {
        let configured = settings.defaultDownloadDirectory.trimmingCharacters(in: .whitespaces)
        if configured.isEmpty { return AppPaths.defaultDownloadsDirectory.path }
        return (configured as NSString).expandingTildeInPath
    }

    /// Resolves and validates (creating if needed) the destination directory.
    ///
    /// Order: `explicitDirectory` → the category's custom directory → default directory plus the
    /// category name when `organizeByCategory` is on → default directory.
    /// - Throws: ``NexusError/pathTraversal(_:)`` for relative paths, ``NexusError/fileSystem(_:)``
    ///   when the directory cannot be created or is not writable.
    public func resolveDirectory(explicitDirectory: String?, categoryID: Int64?,
                                 categories: [DownloadCategory], settings: GeneralSettings) throws -> URL {
        if let explicit = explicitDirectory?.trimmingCharacters(in: .whitespaces), !explicit.isEmpty {
            return try PathSafety.validateDestinationDirectory((explicit as NSString).expandingTildeInPath)
        }
        let base = defaultDirectoryPath(settings: settings)
        if let id = categoryID, let category = categories.first(where: { $0.id == id }) {
            if let custom = category.directory?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
                return try PathSafety.validateDestinationDirectory((custom as NSString).expandingTildeInPath)
            }
            if settings.organizeByCategory {
                let folder = FilenameSanitizer.sanitize(category.name, fallback: "Others")
                return try PathSafety.validateDestinationDirectory((base as NSString).appendingPathComponent(folder))
            }
        }
        return try PathSafety.validateDestinationDirectory(base)
    }

    // MARK: File names

    /// Final destination URL for `fileName` in `directory` under `policy`.
    ///
    /// The name is sanitized. A name counts as taken when the file, its `.nexuspart`, or a name in
    /// `reservedNames` (other active downloads) exists.
    /// - `.rename`: first free `name (n).ext`.
    /// - `.overwrite`: the name as is (the existing file is replaced at finalize time).
    /// - `.fail`: throws ``NexusError/fileExists(_:)`` when taken.
    public func resolveFileURL(directory: URL, fileName: String, policy: FileConflictPolicy,
                               reservedNames: Set<String> = []) throws -> URL {
        let name = FilenameSanitizer.sanitize(fileName)
        let fm = FileManager.default
        let taken: (String) -> Bool = { candidate in
            let url = directory.appendingPathComponent(candidate)
            return reservedNames.contains(candidate)
                || fm.fileExists(atPath: url.path)
                || PathSafety.isSymlink(url)
                || fm.fileExists(atPath: TemporaryFileManager.partialURL(for: url).path)
        }
        switch policy {
        case .overwrite:
            return directory.appendingPathComponent(name)
        case .fail:
            if taken(name) { throw NexusError.fileExists(directory.appendingPathComponent(name).path) }
            return directory.appendingPathComponent(name)
        case .rename:
            return directory.appendingPathComponent(FilenameSanitizer.uniqueName(name, exists: taken))
        }
    }

    // MARK: Free space

    /// Free bytes on the volume of `directory` (nil when unknown).
    public func availableCapacity(at directory: URL) throws -> Int64? {
        try capacityProvider(directory)
    }

    /// Throws ``NexusError/insufficientDiskSpace(required:available:)`` when fewer than
    /// `requiredBytes + reserve` bytes are free. Unknown capacity passes.
    public func ensureFreeSpace(_ requiredBytes: Int64, at directory: URL, reserve: Int64 = 0) throws {
        guard requiredBytes > 0 else { return }
        guard let available = try availableCapacity(at: directory) else { return }
        let needed = requiredBytes + max(0, reserve)
        if available < needed {
            throw NexusError.insufficientDiskSpace(required: needed, available: available)
        }
    }

    @Sendable
    static func systemCapacity(_ directory: URL) throws -> Int64? {
        var probe = directory
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path), probe.path != "/" { probe.deleteLastPathComponent() }
        let values = try probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                        .volumeAvailableCapacityKey])
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values.volumeAvailableCapacity.map(Int64.init)
    }
}
