import Darwin
import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("Native messaging framing")
struct FramingTests {
    @Test("Encode writes a 4-byte little-endian length prefix")
    func header() throws {
        let frame = try NativeMessagingCodec.encode(Data("{}".utf8))
        #expect(Array(frame.prefix(4)) == [2, 0, 0, 0])
        let big = try NativeMessagingCodec.encode(Data(count: 0x0102_03))
        #expect(Array(big.prefix(4)) == [0x03, 0x02, 0x01, 0x00])
        #expect(big.count == 4 + 0x0102_03)
    }

    @Test("Round trip of several messages fed byte by byte")
    func partialFrames() throws {
        let messages = [Data(#"{"a":1}"#.utf8), Data(), Data(String(repeating: "x", count: 70_000).utf8)]
        var stream = Data()
        for m in messages { stream.append(try NativeMessagingCodec.encode(m)) }
        var decoder = NativeMessageFrameDecoder()
        var out: [Data] = []
        for byte in stream {
            decoder.append(Data([byte]))
            while let m = try decoder.nextMessage() { out.append(m) }
        }
        #expect(out == messages)
        #expect(!decoder.hasPartialFrame)
        #expect(throws: Never.self) { try decoder.finish() }
    }

    @Test("Chunks spanning frame boundaries decode correctly")
    func chunkBoundaries() throws {
        var stream = Data()
        for i in 0..<50 { stream.append(try NativeMessagingCodec.encode(Data("message-\(i)".utf8))) }
        var decoder = NativeMessageFrameDecoder()
        var out: [String] = []
        var offset = 0
        var size = 1
        while offset < stream.count {
            let end = min(stream.count, offset + size)
            decoder.append(stream.subdata(in: offset..<end))
            while let m = try decoder.nextMessage() { out.append(String(decoding: m, as: UTF8.self)) }
            offset = end
            size = size % 13 + 1
        }
        #expect(out == (0..<50).map { "message-\($0)" })
    }

    @Test("Oversized frames are rejected from the header alone")
    func oversize() throws {
        #expect(throws: NativeMessagingError.self) {
            try NativeMessagingCodec.encode(Data(count: BrowserProtocolLimits.maxMessageBytes + 1))
        }
        var decoder = NativeMessageFrameDecoder()
        let length = UInt32(BrowserProtocolLimits.maxMessageBytes + 1).littleEndian
        decoder.append(withUnsafeBytes(of: length) { Data($0) })
        #expect(throws: NativeMessagingError.messageTooLarge(BrowserProtocolLimits.maxMessageBytes + 1)) {
            _ = try decoder.nextMessage()
        }
        // Exactly at the limit is fine.
        let atLimit = try NativeMessagingCodec.encode(Data(count: BrowserProtocolLimits.maxMessageBytes))
        var ok = NativeMessageFrameDecoder()
        ok.append(atLimit)
        #expect(try ok.nextMessage()?.count == BrowserProtocolLimits.maxMessageBytes)
    }

    @Test("Reader returns nil at clean EOF and throws on a truncated frame")
    func readerEOF() throws {
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        let writer = NativeMessageWriter(fileDescriptor: fds[1])
        try writer.write(Data("one".utf8))
        try writer.write(Data("two".utf8))
        close(fds[1])
        var reader = NativeMessageReader(fileDescriptor: fds[0])
        #expect(try reader.next() == Data("one".utf8))
        #expect(try reader.next() == Data("two".utf8))
        #expect(try reader.next() == nil)
        close(fds[0])

        #expect(pipe(&fds) == 0)
        let frame = try NativeMessagingCodec.encode(Data("truncated".utf8))
        _ = frame.prefix(7).withUnsafeBytes { write(fds[1], $0.baseAddress, 7) }
        close(fds[1])
        var truncated = NativeMessageReader(fileDescriptor: fds[0])
        #expect(throws: NativeMessagingError.truncatedFrame) { _ = try truncated.next() }
        close(fds[0])
    }

    @Test("Reader honours its deadline")
    func readerTimeout() throws {
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        var reader = NativeMessageReader(fileDescriptor: fds[0])
        #expect(throws: NexusError.timeout) { _ = try reader.next(deadline: MonotonicClock.now() + 0.1) }
    }
}
