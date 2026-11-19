import Foundation
import NexusCore

/// Body bytes of a transfer (HTTP or FTP) as an `AsyncSequence` of `Data` chunks with bounded
/// buffering and real backpressure.
///
/// - Single consumer: iterate it once.
/// - Memory stays bounded: when the consumer falls behind, the producer is paused (see
///   ``StreamBufferLimits``) instead of buffering without limit.
/// - Ending iteration early (breaking out of the loop and dropping the stream) or cancelling the
///   consuming task cancels the underlying network transfer. Iteration then throws
///   `CancellationError` rather than returning a silently truncated body.
/// - Transport failures are thrown from `next()` as ``NexusError`` values.
public struct ByteChunkStream: AsyncSequence, Sendable {
    public typealias Element = Data

    let base: AsyncThrowingStream<Data, any Error>
    let gate: BackpressureGate

    /// Current buffer statistics (``StreamBufferMetrics/maxBufferedBytes`` never exceeds the
    /// configured high-water mark in normal operation).
    public var metrics: StreamBufferMetrics { gate.metrics }

    public func makeAsyncIterator() -> Iterator {
        Iterator(base: base.makeAsyncIterator(), gate: gate)
    }

    public struct Iterator: AsyncIteratorProtocol {
        var base: AsyncThrowingStream<Data, any Error>.Iterator
        let gate: BackpressureGate

        public mutating func next() async throws -> Data? {
            guard let chunk = try await base.next() else {
                if Task.isCancelled { throw CancellationError() }
                return nil
            }
            gate.didConsume(chunk.count)
            return chunk
        }
    }

    /// Reads the whole body into memory, failing when it exceeds `maxBytes`.
    public func collect(maxBytes: Int) async throws -> Data {
        var data = Data()
        for try await chunk in self {
            guard data.count + chunk.count <= maxBytes else {
                throw NexusError.unsupported("response body exceeds \(maxBytes) bytes")
            }
            data.append(chunk)
        }
        return data
    }

    /// Creates a connected stream/producer pair. `onTermination` runs once when the consumer
    /// stops early (cancellation or the stream being dropped) or the producer finishes.
    static func make(
        limits: StreamBufferLimits,
        onTermination: @escaping @Sendable (_ cancelledByConsumer: Bool) -> Void
    ) -> (ByteChunkStream, ChunkProducer) {
        let gate = BackpressureGate(limits: limits)
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .unbounded)
        continuation.onTermination = { termination in
            gate.terminate()
            switch termination {
            case .cancelled: onTermination(true)
            case .finished: onTermination(false)
            @unknown default: onTermination(true)
            }
        }
        return (ByteChunkStream(base: stream, gate: gate), ChunkProducer(continuation: continuation, gate: gate))
    }
}

/// Producer side of a ``ByteChunkStream``.
struct ChunkProducer: Sendable {
    let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    let gate: BackpressureGate

    /// Push-based delivery (URLSession): accounts the bytes (possibly pausing via the gate's
    /// handlers) and enqueues the chunk.
    func yield(_ data: Data) {
        guard !data.isEmpty else { return }
        gate.didProduce(data.count)
        continuation.yield(data)
    }

    /// Pull-based delivery (FTP): enqueues the chunk, then waits while the consumer is behind.
    func send(_ data: Data) async {
        yield(data)
        await gate.waitWhilePaused()
    }

    func finish(throwing error: (any Error)? = nil) {
        gate.terminate()
        if let error {
            continuation.finish(throwing: NexusError.wrap(error))
        } else {
            continuation.finish()
        }
    }
}
