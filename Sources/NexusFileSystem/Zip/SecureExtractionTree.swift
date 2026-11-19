import Foundation
import NexusCore

/// Creates directories and files below an extraction root using `*at()` system calls on
/// directory descriptors opened with `O_NOFOLLOW`, so existing symlinks — even ones swapped in
/// concurrently — can never redirect writes outside the root.
final class SecureExtractionTree {
    let root: URL
    private let rootFD: Int32
    /// Everything created by this tree (for cleanup on failure), in creation order.
    private(set) var createdFiles: [URL] = []
    private(set) var createdDirectories: [URL] = []

    init(root: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: root.path, isDirectory: &isDir) {
            do {
                try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            } catch {
                throw NexusError.fileSystem("Cannot create \(root.path): \(error.localizedDescription)")
            }
        } else if !isDir.boolValue {
            throw NexusError.fileSystem("\(root.path) is not a directory")
        }
        self.root = root.standardizedFileURL
        rootFD = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard rootFD >= 0 else { throw POSIX.error("open", path: root.path) }
    }

    deinit {
        close(rootFD)
    }

    /// Opens (creating as needed) the directory at `components` below the root. Caller closes.
    func openDirectory(_ components: [String]) throws -> Int32 {
        var fd = dup(rootFD)
        guard fd >= 0 else { throw POSIX.error("dup", path: root.path) }
        var url = root
        for component in components {
            url.appendPathComponent(component, isDirectory: true)
            if mkdirat(fd, component, 0o755) == 0 {
                createdDirectories.append(url)
            } else if errno != EEXIST {
                let code = errno
                close(fd)
                throw POSIX.error("mkdir", path: url.path, code: code)
            }
            let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(fd)
            guard next >= 0 else {
                if code == ELOOP || code == ENOTDIR {
                    throw NexusError.pathTraversal("\(url.path) is a symbolic link or not a directory")
                }
                throw POSIX.error("open", path: url.path, code: code)
            }
            fd = next
        }
        return fd
    }

    /// Creates a new regular file (replacing an existing regular file entry without following
    /// links) with exactly `permissions`. Returns an open write descriptor; caller closes.
    func createFile(_ components: [String], permissions: mode_t) throws -> (fd: Int32, url: URL) {
        guard let name = components.last else { throw NexusError.pathTraversal("empty path") }
        let dirFD = try openDirectory(Array(components.dropLast()))
        defer { close(dirFD) }
        var url = root
        for c in components { url.appendPathComponent(c) }

        var st = stat()
        if fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
            let type = st.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFLNK else {
                throw NexusError.fileExists(url.path)
            }
            // Remove the entry itself (a symlink is unlinked, never followed).
            guard unlinkat(dirFD, name, 0) == 0 else { throw POSIX.error("unlink", path: url.path) }
        }
        let fd = openat(dirFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, permissions)
        guard fd >= 0 else { throw POSIX.error("create", path: url.path) }
        _ = fchmod(fd, permissions)
        createdFiles.append(url)
        return (fd, url)
    }

    /// Ensures a directory entry exists.
    func createDirectory(_ components: [String]) throws {
        let fd = try openDirectory(components)
        close(fd)
    }

    /// Best-effort removal of everything this tree created (files, then empty directories).
    func rollback() {
        for file in createdFiles.reversed() { unlink(file.path) }
        for dir in createdDirectories.reversed() { rmdir(dir.path) }
        createdFiles.removeAll()
        createdDirectories.removeAll()
    }
}
