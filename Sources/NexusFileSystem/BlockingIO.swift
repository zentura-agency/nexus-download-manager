import Foundation
import NexusCore
import os

/// Runs blocking file-system work (hashing, extraction, copies, fsync) on a dedicated dispatch
/// queue so it never occupies the main thread or Swift's cooperative thread pool.
enum BlockingIO {
    private static let queue = DispatchQueue(label: "com.nexusdm.filesystem.io", qos: .utility,
                                             attributes: .concurrent)

    /// Runs `work` off the cooperative pool. Cancelling the calling task sets the flag passed to
    /// `work`, which should check it between chunks.
    static func run<T: Sendable>(_ work: @escaping @Sendable (CancellationFlag) throws -> T) async throws -> T {
        let flag = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, any Error>) in
                queue.async {
                    do {
                        cont.resume(returning: try work(flag))
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }
}

/// Cooperative cancellation signal for work running outside Swift tasks.
final class CancellationFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    func cancel() { state.withLock { $0 = true } }

    var isCancelled: Bool { state.withLock { $0 } }

    /// Throws `CancellationError` once cancelled.
    func check() throws {
        if isCancelled { throw CancellationError() }
    }
}

/// POSIX helpers.
enum POSIX {
    /// Current `errno` as a ``NexusError``.
    static func error(_ operation: String, path: String, code: Int32 = errno) -> NexusError {
        if code == ENOSPC { return .insufficientDiskSpace(required: 0, available: 0) }
        if code == EEXIST { return .fileExists(path) }
        if code == ELOOP { return .pathTraversal("symbolic link at \(path)") }
        return .fileSystem("\(operation) \(path): \(String(cString: strerror(code)))")
    }

    /// `fsync`, preferring `F_FULLFSYNC` (flushes the drive cache) when `full` is set.
    static func sync(_ fd: Int32, full: Bool) -> Bool {
        if full, fcntl(fd, F_FULLFSYNC) == 0 { return true }
        return fsync(fd) == 0
    }

    /// Flushes a directory entry change (after rename/create).
    static func syncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }
}
