import Foundation
import NexusCore

/// Errors produced while framing or unframing messages.
public enum NativeMessagingError: Error, Sendable, Hashable, CustomStringConvertible {
    /// A frame announced (or a payload has) more bytes than allowed.
    case messageTooLarge(Int)
    /// The stream ended in the middle of a frame.
    case truncatedFrame

    public var description: String {
        switch self {
        case .messageTooLarge(let n): return "message of \(n) bytes exceeds the limit"
        case .truncatedFrame: return "stream ended inside a frame"
        }
    }
}

/// Chrome/Firefox native messaging framing: a 4-byte little-endian length followed by
/// that many bytes of UTF-8 JSON. The same framing is used on the app IPC socket.
public enum NativeMessagingCodec {
    public static let headerSize = 4

    /// Frames `payload`. Throws when it exceeds `maxMessageBytes`.
    public static func encode(_ payload: Data,
                              maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) throws -> Data {
        guard payload.count <= maxMessageBytes, payload.count <= Int(UInt32.max) else {
            throw NativeMessagingError.messageTooLarge(payload.count)
        }
        var frame = Data(capacity: headerSize + payload.count)
        let length = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: length) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    /// JSON-encodes and frames a value.
    public static func encode<T: Encodable>(json value: T,
                                            maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encode(try encoder.encode(value), maxMessageBytes: maxMessageBytes)
    }

    /// Reads the little-endian length from the first four bytes of `header`.
    static func length(fromHeader header: some Collection<UInt8>) -> Int {
        var value: UInt32 = 0
        for (i, b) in header.prefix(headerSize).enumerated() {
            value |= UInt32(b) << (8 * UInt32(i))
        }
        return Int(value)
    }
}

/// Incremental frame decoder: feed arbitrary chunks with ``append(_:)`` and pull whole
/// messages with ``nextMessage()``. Oversized frames are rejected as soon as their
/// header arrives, before any payload is buffered.
public struct NativeMessageFrameDecoder: Sendable {
    public let maxMessageBytes: Int
    private var buffer: [UInt8] = []
    private var readOffset = 0

    public init(maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) {
        self.maxMessageBytes = maxMessageBytes
    }

    /// Bytes received but not yet returned as a message.
    public var bufferedByteCount: Int { buffer.count - readOffset }

    /// True when some bytes of an incomplete frame are buffered (EOF now would be a truncation).
    public var hasPartialFrame: Bool { bufferedByteCount > 0 }

    /// Number of bytes still needed to complete the current frame (header first).
    public var bytesNeeded: Int {
        let available = bufferedByteCount
        guard available >= NativeMessagingCodec.headerSize else { return NativeMessagingCodec.headerSize - available }
        let length = NativeMessagingCodec.length(fromHeader: buffer[readOffset...])
        return max(0, NativeMessagingCodec.headerSize + length - available)
    }

    public mutating func append(_ data: Data) {
        guard !data.isEmpty else { return }
        if readOffset > 0, readOffset >= buffer.count / 2 {
            buffer.removeFirst(readOffset)
            readOffset = 0
        }
        buffer.append(contentsOf: data)
    }

    /// Returns the next complete message payload, or nil when more bytes are needed.
    public mutating func nextMessage() throws -> Data? {
        guard bufferedByteCount >= NativeMessagingCodec.headerSize else { return nil }
        let length = NativeMessagingCodec.length(fromHeader: buffer[readOffset...])
        guard length <= maxMessageBytes else { throw NativeMessagingError.messageTooLarge(length) }
        guard bufferedByteCount >= NativeMessagingCodec.headerSize + length else { return nil }
        let start = readOffset + NativeMessagingCodec.headerSize
        let payload = Data(buffer[start..<(start + length)])
        readOffset = start + length
        if readOffset == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        }
        return payload
    }

    /// Call at end of stream: throws ``NativeMessagingError/truncatedFrame`` if a partial frame is pending.
    public func finish() throws {
        if hasPartialFrame { throw NativeMessagingError.truncatedFrame }
    }
}

/// Reads framed messages from a file descriptor (stdin of the native host, or a socket).
public struct NativeMessageReader {
    public let fileDescriptor: Int32
    private var decoder: NativeMessageFrameDecoder

    public init(fileDescriptor: Int32, maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) {
        self.fileDescriptor = fileDescriptor
        self.decoder = NativeMessageFrameDecoder(maxMessageBytes: maxMessageBytes)
    }

    public init(fileHandle: FileHandle, maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) {
        self.init(fileDescriptor: fileHandle.fileDescriptor, maxMessageBytes: maxMessageBytes)
    }

    /// Returns the next message, or nil at a clean end of file.
    /// - Parameter deadline: absolute ``MonotonicClock`` deadline for the whole message (nil = wait forever).
    /// - Throws: ``NativeMessagingError`` for oversize/truncated frames, ``NexusError/timeout``.
    public mutating func next(deadline: TimeInterval? = nil) throws -> Data? {
        while true {
            if let message = try decoder.nextMessage() { return message }
            let chunk = try FileDescriptorIO.readSome(fileDescriptor, maxCount: min(64 * 1024, max(4, decoder.bytesNeeded)),
                                                      deadline: deadline)
            if chunk.isEmpty {
                try decoder.finish()
                return nil
            }
            decoder.append(chunk)
        }
    }
}

/// Writes framed messages to a file descriptor.
public struct NativeMessageWriter: Sendable {
    public let fileDescriptor: Int32
    public let maxMessageBytes: Int

    public init(fileDescriptor: Int32, maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) {
        self.fileDescriptor = fileDescriptor
        self.maxMessageBytes = maxMessageBytes
    }

    public func write(_ payload: Data, deadline: TimeInterval? = nil) throws {
        let frame = try NativeMessagingCodec.encode(payload, maxMessageBytes: maxMessageBytes)
        try FileDescriptorIO.writeAll(fileDescriptor, frame, deadline: deadline)
    }
}
