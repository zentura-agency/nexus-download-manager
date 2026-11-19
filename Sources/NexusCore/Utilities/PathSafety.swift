import Foundation

/// Guards against path traversal and symlink escapes when turning untrusted
/// relative paths (torrent file lists, ZIP entries, browser-provided names)
/// into filesystem locations.
public enum PathSafety {
    /// Validates a relative path made of "/"-separated components and returns the
    /// sanitized component list. Rejects absolute paths, "..", ".", empty components,
    /// NUL bytes and backslash traversal.
    public static func validatedComponents(of relativePath: String) throws -> [String] {
        guard !relativePath.isEmpty else { throw NexusError.pathTraversal("empty path") }
        guard !relativePath.contains("\0") else { throw NexusError.pathTraversal("NUL byte in path") }
        if relativePath.hasPrefix("/") || relativePath.hasPrefix("~") {
            throw NexusError.pathTraversal(relativePath)
        }
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        var components: [String] = []
        for raw in normalized.split(separator: "/", omittingEmptySubsequences: true) {
            let c = String(raw)
            if c == "." { continue }
            if c == ".." { throw NexusError.pathTraversal(relativePath) }
            if c.contains(":") && components.isEmpty && c.count == 2 && c.hasSuffix(":") {
                // Windows drive letter "C:"
                throw NexusError.pathTraversal(relativePath)
            }
            let safe = FilenameSanitizer.sanitize(c, fallback: "_")
            components.append(safe)
        }
        guard !components.isEmpty else { throw NexusError.pathTraversal(relativePath) }
        return components
    }

    /// Resolves `relativePath` inside `root`, guaranteeing the result stays within `root`
    /// even when intermediate directories are symlinks.
    public static func resolve(_ relativePath: String, within root: URL) throws -> URL {
        let components = try validatedComponents(of: relativePath)
        var url = root.standardizedFileURL
        for c in components { url.appendPathComponent(c) }
        try ensure(url, isWithin: root)
        return url
    }

    /// Throws if `url` (after resolving symlinks of its existing ancestors) is not inside `root`.
    public static func ensure(_ url: URL, isWithin root: URL) throws {
        let rootResolved = root.standardizedFileURL.resolvingSymlinksInPath().path
        let resolved = resolvedExistingPrefix(url.standardizedFileURL).path
        let rootWithSlash = rootResolved.hasSuffix("/") ? rootResolved : rootResolved + "/"
        guard resolved == rootResolved || resolved.hasPrefix(rootWithSlash) else {
            throw NexusError.pathTraversal(url.path)
        }
    }

    /// Resolves symlinks for the longest existing ancestor and re-appends the rest.
    static func resolvedExistingPrefix(_ url: URL) -> URL {
        var existing = url
        var tail: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: existing.path) && existing.path != "/" {
            tail.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var result = existing.resolvingSymlinksInPath()
        for t in tail { result.appendPathComponent(t) }
        return result.standardizedFileURL
    }

    /// True if the path is an existing symbolic link.
    public static func isSymlink(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Validates that a user-chosen directory is an absolute, existing, writable directory.
    public static func validateDestinationDirectory(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw NexusError.pathTraversal("destination must be absolute: \(path)") }
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDir: ObjCBool = false
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            do { try fm.createDirectory(at: url, withIntermediateDirectories: true) } catch {
                throw NexusError.fileSystem("Cannot create directory \(url.path): \(error.localizedDescription)")
            }
        } else if !isDir.boolValue {
            throw NexusError.fileSystem("\(url.path) is not a directory")
        }
        guard fm.isWritableFile(atPath: url.path) else {
            throw NexusError.fileSystem("\(url.path) is not writable")
        }
        return url
    }
}
