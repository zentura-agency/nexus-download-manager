import Darwin
import Foundation
import NexusCore

/// Low-level, poll(2)-based I/O on file descriptors with deadlines. Works for both
/// blocking descriptors (stdin/stdout) and non-blocking sockets. Deadlines are
/// absolute ``MonotonicClock`` times; `nil` waits indefinitely.
enum FileDescriptorIO {
    /// Waits until `fd` is ready for `events` (POLLIN/POLLOUT).
    static func waitReady(_ fd: Int32, events: Int16, deadline: TimeInterval?) throws {
        while true {
            var timeoutMS: Int32 = -1
            if let deadline {
                let remaining = deadline - MonotonicClock.now()
                guard remaining > 0 else { throw NexusError.timeout }
                timeoutMS = Int32(min(Double(Int32.max), max(1, (remaining * 1000).rounded(.up))))
            }
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let rc = poll(&pfd, 1, timeoutMS)
            if rc > 0 {
                // POLLHUP/POLLERR still let read/write report EOF or the precise error.
                return
            }
            if rc == 0 { throw NexusError.timeout }
            if errno == EINTR { continue }
            throw posixError("poll")
        }
    }

    /// Reads up to `maxCount` bytes. Returns an empty `Data` at end of file.
    static func readSome(_ fd: Int32, maxCount: Int, deadline: TimeInterval?) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: max(1, maxCount))
        while true {
            try waitReady(fd, events: Int16(POLLIN), deadline: deadline)
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 { return Data(buffer[0..<n]) }
            if n == 0 { return Data() }
            if errno == EINTR || errno == EAGAIN { continue }
            if errno == ECONNRESET { return Data() }
            throw posixError("read")
        }
    }

    /// Writes all of `data`.
    static func writeAll(_ fd: Int32, _ data: Data, deadline: TimeInterval?) throws {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            try waitReady(fd, events: Int16(POLLOUT), deadline: deadline)
            let n = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return write(fd, base + offset, raw.count - offset)
            }
            if n > 0 { offset += n; continue }
            if n < 0, errno == EINTR || errno == EAGAIN { continue }
            throw posixError("write")
        }
    }

    static func posixError(_ operation: String, code: Int32 = errno) -> NexusError {
        .ipc("\(operation) failed: \(String(cString: strerror(code)))")
    }

    /// Deadline `seconds` from now (nil when `seconds` is nil or not positive).
    static func deadline(after seconds: TimeInterval?) -> TimeInterval? {
        guard let seconds, seconds > 0 else { return nil }
        return MonotonicClock.now() + seconds
    }
}
