import Foundation
import NexusCore

/// Random-access writer for a partial download file (`<name>.nexuspart`).
///
/// - Opens/creates the file with `O_RDWR | O_CREAT | O_NOFOLLOW` and mode `0644` (an existing
///   partial is reused for resume; a symlink planted at the path is refused).
/// - Optional preallocation extends the file to its final size with `ftruncate` (sparse).
/// - ``write(_:at:)`` uses `pwrite`, looping over short writes and `EINTR`.
/// - Writes from many connections are serialized by the actor; disjoint ranges may arrive in any
///   order. Designed for 256 KiB – 1 MiB chunks.
/// - The actor runs on its own serial dispatch queue, so blocking I/O never occupies the main
///   thread or the cooperative thread pool.
public actor SparseFileWriter {
    public nonisolated let url: URL
    private let executorQueue: DispatchSerialQueue
    private var fd: Int32
    private var written: Int64 = 0

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        executorQueue.asUnownedSerialExecutor()
    }

    /// Opens (or creates) the file.
    /// - Parameters:
    ///   - url: partial file location (see ``TemporaryFileManager/partialURL(for:)``).
    ///   - preallocateSize: when set and larger than the current size, the file is extended to it.
    ///   - truncate: discard existing content (fresh download instead of resume).
    public init(url: URL, preallocateSize: Int64? = nil, truncate: Bool = false) throws {
        self.url = url
        self.executorQueue = DispatchSerialQueue(label: "com.nexusdm.sparse-writer")
        var flags = O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC
        if truncate { flags |= O_TRUNC }
        let descriptor = open(url.path, flags, 0o644)
        guard descriptor >= 0 else { throw POSIX.error("open", path: url.path) }
        var st = stat()
        guard fstat(descriptor, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(descriptor)
            throw NexusError.fileSystem("\(url.path) is not a regular file")
        }
        if let size = preallocateSize, size > st.st_size {
            guard ftruncate(descriptor, off_t(size)) == 0 else {
                let code = errno
                Darwin.close(descriptor)
                throw POSIX.error("preallocate", path: url.path, code: code)
            }
        }
        self.fd = descriptor
    }

    deinit {
        if fd >= 0 { Darwin.close(fd) }
    }

    /// Writes `data` at absolute file offset `offset`.
    public func write(_ data: Data, at offset: Int64) throws {
        guard fd >= 0 else { throw NexusError.fileSystem("\(url.path) is closed") }
        guard offset >= 0 else { throw NexusError.invalidArgument("negative offset") }
        guard !data.isEmpty else { return }
        let descriptor = fd
        let path = url.path
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var done = 0
            while done < raw.count {
                let n = pwrite(descriptor, base + done, raw.count - done, off_t(offset) + off_t(done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw POSIX.error("write", path: path)
                }
                if n == 0 { throw NexusError.fileSystem("write \(path): no progress") }
                done += n
            }
        }
        written += Int64(data.count)
    }

    /// Flushes data to stable storage. `full` uses `F_FULLFSYNC` (use at completion).
    public func synchronize(full: Bool = false) throws {
        guard fd >= 0 else { return }
        guard POSIX.sync(fd, full: full) else { throw POSIX.error("fsync", path: url.path) }
    }

    /// Sets the file length (e.g. dropping bytes beyond a verified prefix).
    public func truncate(to size: Int64) throws {
        guard fd >= 0 else { throw NexusError.fileSystem("\(url.path) is closed") }
        guard size >= 0, ftruncate(fd, off_t(size)) == 0 else { throw POSIX.error("truncate", path: url.path) }
    }

    /// Current file length in bytes (includes preallocated space).
    public func currentSize() throws -> Int64 {
        guard fd >= 0 else { throw NexusError.fileSystem("\(url.path) is closed") }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw POSIX.error("stat", path: url.path) }
        return Int64(st.st_size)
    }

    /// Bytes written through this writer since it was opened.
    public var bytesWritten: Int64 { written }

    public var isOpen: Bool { fd >= 0 }

    /// Closes the file (idempotent). Call ``synchronize(full:)`` first when durability matters.
    public func close() throws {
        guard fd >= 0 else { return }
        let descriptor = fd
        fd = -1
        guard Darwin.close(descriptor) == 0 else { throw POSIX.error("close", path: url.path) }
    }
}
