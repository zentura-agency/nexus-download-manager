import Foundation
import NexusCore

/// Little-endian reader over a byte array (bounds-checked; throws on truncation).
struct ZipByteReader {
    let bytes: [UInt8]

    func u16(_ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { throw ZipFormatError.truncated }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    func u32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { throw ZipFormatError.truncated }
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(bytes[offset + i]) << (8 * UInt32(i)) }
        return v
    }

    func u64(_ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { throw ZipFormatError.truncated }
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(bytes[offset + i]) << (8 * UInt64(i)) }
        return v
    }

    func slice(_ offset: Int, _ count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0, offset + count <= bytes.count else { throw ZipFormatError.truncated }
        return Array(bytes[offset..<(offset + count)])
    }
}

/// Structural problems in an archive (mapped to ``NexusError`` at the API boundary).
enum ZipFormatError: Error {
    case truncated
    case invalid(String)

    var nexusError: NexusError {
        switch self {
        case .truncated: return .fileSystem("Invalid ZIP archive: truncated structure")
        case .invalid(let s): return .fileSystem("Invalid ZIP archive: \(s)")
        }
    }
}

/// Read-only random access to the archive file via `pread`.
final class ZipFileHandle {
    let fd: Int32
    let size: UInt64
    let path: String

    init(url: URL) throws {
        path = url.path
        fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIX.error("open", path: url.path) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw NexusError.fileSystem("\(url.path) is not a regular file")
        }
        size = UInt64(st.st_size)
    }

    deinit {
        close(fd)
    }

    /// Reads exactly `count` bytes at `offset`.
    func read(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else { throw ZipFormatError.truncated }
        var buffer = [UInt8](repeating: 0, count: count)
        try buffer.withUnsafeMutableBytes { raw in
            try read(into: raw, at: offset)
        }
        return buffer
    }

    /// Fills `buffer` completely from `offset`.
    func read(into buffer: UnsafeMutableRawBufferPointer, at offset: UInt64) throws {
        guard let base = buffer.baseAddress else { return }
        var done = 0
        while done < buffer.count {
            let n = pread(fd, base + done, buffer.count - done, off_t(offset) + off_t(done))
            if n < 0 {
                if errno == EINTR { continue }
                throw POSIX.error("read", path: path)
            }
            if n == 0 { throw ZipFormatError.truncated }
            done += n
        }
    }
}
