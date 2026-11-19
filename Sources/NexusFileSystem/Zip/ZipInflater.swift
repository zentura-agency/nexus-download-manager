import Compression
import Foundation
import NexusCore

/// Streams one entry's data (stored or raw DEFLATE) from the archive into a file descriptor,
/// computing CRC-32 and enforcing an output byte limit so lying headers cannot inflate beyond
/// what was validated.
enum ZipInflater {
    static let bufferSize = 256 * 1024

    /// Writes the decoded entry to `output` and returns (bytes written, CRC-32).
    /// - Parameter outputLimit: hard cap on decoded bytes (the declared uncompressed size).
    static func extract(_ entry: ZipEntry, from file: ZipFileHandle, to output: Int32, outputPath: String,
                        outputLimit: UInt64, cancellation: CancellationFlag) throws -> (UInt64, UInt32) {
        switch entry.method {
        case ZipEntry.methodStored:
            return try copyStored(entry, from: file, to: output, outputPath: outputPath,
                                  outputLimit: outputLimit, cancellation: cancellation)
        case ZipEntry.methodDeflate:
            return try inflate(entry, from: file, to: output, outputPath: outputPath,
                               outputLimit: outputLimit, cancellation: cancellation)
        default:
            throw NexusError.unsupported("ZIP compression method \(entry.method)")
        }
    }

    private static func copyStored(_ entry: ZipEntry, from file: ZipFileHandle, to output: Int32, outputPath: String,
                                   outputLimit: UInt64, cancellation: CancellationFlag) throws -> (UInt64, UInt32) {
        guard entry.compressedSize <= outputLimit else {
            throw NexusError.unsupported("ZIP entry larger than declared")
        }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        var crc = CRC32()
        var done: UInt64 = 0
        while done < entry.compressedSize {
            try cancellation.check()
            let n = Int(min(UInt64(bufferSize), entry.compressedSize - done))
            let chunk = UnsafeMutableRawBufferPointer(rebasing: buffer[0..<n])
            try file.read(into: chunk, at: entry.dataOffset + done)
            crc.update(UnsafeRawBufferPointer(chunk))
            try writeAll(UnsafeRawBufferPointer(chunk), to: output, path: outputPath)
            done += UInt64(n)
        }
        return (done, crc.value)
    }

    private static func inflate(_ entry: ZipEntry, from file: ZipFileHandle, to output: Int32, outputPath: String,
                                outputLimit: UInt64, cancellation: CancellationFlag) throws -> (UInt64, UInt32) {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), exactly what ZIP method 8 stores.
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw NexusError.fileSystem("Cannot initialize DEFLATE decoder")
        }
        defer { compression_stream_destroy(stream) }

        let input = UnsafeMutableRawBufferPointer.allocate(byteCount: bufferSize, alignment: 16)
        let outputBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer {
            input.deallocate()
            outputBuffer.deallocate()
        }
        guard let inBase = input.baseAddress?.assumingMemoryBound(to: UInt8.self),
              let outBase = outputBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
            throw NexusError.fileSystem("allocation failed")
        }

        var crc = CRC32()
        var consumed: UInt64 = 0
        var produced: UInt64 = 0
        stream.pointee.src_ptr = UnsafePointer(inBase)
        stream.pointee.src_size = 0
        stream.pointee.dst_ptr = outBase
        stream.pointee.dst_size = bufferSize

        while true {
            try cancellation.check()
            if stream.pointee.src_size == 0, consumed < entry.compressedSize {
                let n = Int(min(UInt64(bufferSize), entry.compressedSize - consumed))
                try file.read(into: UnsafeMutableRawBufferPointer(rebasing: input[0..<n]), at: entry.dataOffset + consumed)
                consumed += UInt64(n)
                stream.pointee.src_ptr = UnsafePointer(inBase)
                stream.pointee.src_size = n
            }
            let finalize = consumed == entry.compressedSize
            let sourceBefore = stream.pointee.src_size
            let status = compression_stream_process(stream, finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let count = bufferSize - stream.pointee.dst_size
            if count > 0 {
                produced += UInt64(count)
                guard produced <= outputLimit else {
                    throw NexusError.unsupported("ZIP entry inflates beyond its declared size")
                }
                let chunk = UnsafeRawBufferPointer(start: outBase, count: count)
                crc.update(chunk)
                try writeAll(chunk, to: output, path: outputPath)
                stream.pointee.dst_ptr = outBase
                stream.pointee.dst_size = bufferSize
            }
            switch status {
            case COMPRESSION_STATUS_END:
                return (produced, crc.value)
            case COMPRESSION_STATUS_OK:
                if finalize, count == 0, stream.pointee.src_size == sourceBefore {
                    throw NexusError.fileSystem("Invalid ZIP archive: truncated DEFLATE stream")
                }
            default:
                throw NexusError.fileSystem("Invalid ZIP archive: corrupt DEFLATE data")
            }
        }
    }

    static func writeAll(_ buffer: UnsafeRawBufferPointer, to fd: Int32, path: String) throws {
        guard let base = buffer.baseAddress else { return }
        var done = 0
        while done < buffer.count {
            let n = write(fd, base + done, buffer.count - done)
            if n < 0 {
                if errno == EINTR { continue }
                throw POSIX.error("write", path: path)
            }
            done += n
        }
    }
}
