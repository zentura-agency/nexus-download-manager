import CryptoKit
import Foundation
import NexusCore

/// Streaming SHA-256 (CryptoKit) over files in 1 MiB chunks — constant memory, off the main
/// thread and the cooperative pool, cancellable between chunks.
public struct HashingService: FileHashing {
    public static let chunkSize = 1 << 20

    public init() {}

    /// Lowercase hex SHA-256 of the file at `url`. `progress` receives the cumulative bytes hashed.
    /// - Throws: `CancellationError` when the calling task is cancelled,
    ///   ``NexusError/fileSystem(_:)`` on read errors.
    public func sha256(of url: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String {
        try await BlockingIO.run { flag in
            let fd = open(url.path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { throw POSIX.error("open", path: url.path) }
            defer { close(fd) }
            var hasher = SHA256()
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Self.chunkSize, alignment: 16)
            defer { buffer.deallocate() }
            var total: Int64 = 0
            while true {
                try flag.check()
                let n = read(fd, buffer.baseAddress, Self.chunkSize)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw POSIX.error("read", path: url.path)
                }
                if n == 0 { break }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[0..<n]))
                total += Int64(n)
                progress?(total)
            }
            return Self.hex(hasher.finalize())
        }
    }

    /// Lowercase hex SHA-256 of in-memory data.
    public static func sha256Hex(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        let table = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(64)
        for byte in digest {
            out.append(table[Int(byte >> 4)])
            out.append(table[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}
