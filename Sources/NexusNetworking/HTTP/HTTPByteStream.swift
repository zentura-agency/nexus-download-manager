import Foundation
import NexusCore

/// One in-flight HTTP request: the response head followed by the body as a backpressured
/// ``ByteChunkStream``. Created by ``HTTPClient/stream(_:bufferLimits:)``; the request starts
/// immediately.
///
/// Typical engine usage:
/// ```swift
/// let transfer = client.stream(spec)
/// let response = try await transfer.response()
/// let checked = try HTTPResponseValidator.validate(response, for: spec, expected: identity)
/// for try await chunk in transfer.body {
///     try await writer.write(chunk, at: offset); offset += Int64(chunk.count)
/// }
/// ```
/// Cancelling the consuming task, dropping the stream, or calling ``cancel()`` cancels the
/// underlying `URLSessionDataTask`.
public final class HTTPByteStream: Sendable {
    /// The request as issued.
    public let request: HTTPRequestSpec
    /// Response body chunks (iterate once).
    public let body: ByteChunkStream

    let context: HTTPTaskContext
    let task: URLSessionDataTask?

    init(request: HTTPRequestSpec, body: ByteChunkStream, context: HTTPTaskContext, task: URLSessionDataTask?) {
        self.request = request
        self.body = body
        self.context = context
        self.task = task
    }

    /// Waits for the response head (after redirects). Throws ``NexusError`` on transport errors,
    /// rejected redirects (``NexusError/insecureRedirect(from:to:)``,
    /// ``NexusError/tooManyRedirects``) or cancellation. The status code is *not* checked here —
    /// use ``HTTPResponseValidator``.
    public func response() async throws -> HTTPURLResponse {
        let task = self.task
        return try await withTaskCancellationHandler {
            try await context.awaitResponse()
        } onCancel: {
            task?.cancel()
        }
    }

    /// URL after redirects (the original URL until a redirect happens).
    public var finalURL: URL { context.finalURL }

    /// Number of redirects followed so far.
    public var redirectCount: Int { context.redirects }

    /// Buffer statistics of ``body``.
    public var metrics: StreamBufferMetrics { body.metrics }

    /// Cancels the transfer. Pending `response()` / body iteration fail with
    /// ``NexusError/cancelled``.
    public func cancel() {
        task?.cancel()
    }
}
