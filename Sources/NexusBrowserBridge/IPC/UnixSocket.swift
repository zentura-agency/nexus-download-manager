import Darwin
import Foundation
import NexusCore

/// Helpers for AF_UNIX stream sockets.
enum UnixSocket {
    /// `sun_path` holds 104 bytes including the terminating NUL.
    static let maxPathBytes = 103

    /// Builds a `sockaddr_un` for `path`, rejecting paths that do not fit.
    static func address(for path: String) throws -> sockaddr_un {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count <= maxPathBytes else {
            throw NexusError.ipc("socket path is too long (\(bytes.count) bytes, max \(maxPathBytes))")
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return addr
    }

    /// Creates a stream socket with SO_NOSIGPIPE and close-on-exec set.
    static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw FileDescriptorIO.posixError("socket") }
        configure(fd)
        return fd
    }

    /// Applies SO_NOSIGPIPE and FD_CLOEXEC to a socket descriptor.
    static func configure(_ fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    static func setNonBlocking(_ fd: Int32, _ enabled: Bool) {
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return }
        _ = fcntl(fd, F_SETFL, enabled ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK))
    }

    static func bind(_ fd: Int32, path: String) throws {
        var addr = try address(for: path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { throw FileDescriptorIO.posixError("bind") }
    }

    /// Outcome of a connection attempt.
    enum ConnectResult {
        case connected(Int32)
        /// Nothing is listening (missing socket file or connection refused).
        case unavailable(String)
    }

    /// Connects to `path` within `timeout` seconds. The returned descriptor is non-blocking.
    static func connect(path: String, timeout: TimeInterval) throws -> ConnectResult {
        var addr = try address(for: path)
        let fd = try makeSocket()
        setNonBlocking(fd, true)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc == 0 { return .connected(fd) }
        let code = errno
        switch code {
        case EINPROGRESS, EAGAIN, EINTR:
            do {
                try FileDescriptorIO.waitReady(fd, events: Int16(POLLOUT), deadline: FileDescriptorIO.deadline(after: timeout))
            } catch {
                close(fd)
                throw error
            }
            var soError: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len)
            if soError == 0 { return .connected(fd) }
            close(fd)
            return .unavailable(String(cString: strerror(soError)))
        case ENOENT, ECONNREFUSED, ENOTDIR:
            close(fd)
            return .unavailable(String(cString: strerror(code)))
        default:
            close(fd)
            throw FileDescriptorIO.posixError("connect", code: code)
        }
    }

    /// Effective uid of the peer of a connected Unix socket.
    static func peerUID(_ fd: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        return uid
    }

    /// True when `path` exists and is a socket file (lstat, symlinks are not followed).
    static func isSocketFile(_ path: String) -> Bool? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return (st.st_mode & S_IFMT) == S_IFSOCK
    }
}
