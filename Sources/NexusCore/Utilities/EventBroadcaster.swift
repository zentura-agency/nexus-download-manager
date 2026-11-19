import Foundation
import os

/// Multicast AsyncStream publisher. Each call to ``stream(bufferingNewest:)`` returns
/// an independent subscription; subscriptions end when the consumer's task is cancelled
/// or ``finish()`` is called.
public final class EventBroadcaster<Element: Sendable>: Sendable {
    private let continuations = OSAllocatedUnfairLock<[UUID: AsyncStream<Element>.Continuation]>(initialState: [:])

    public init() {}

    /// Subscribe. `bufferingNewest` bounds memory if the consumer is slow.
    public func stream(bufferingNewest limit: Int = 256) -> AsyncStream<Element> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Element>.makeStream(bufferingPolicy: .bufferingNewest(limit))
        continuation.onTermination = { [weak self] _ in
            self?.continuations.withLock { _ = $0.removeValue(forKey: id) }
        }
        continuations.withLock { $0[id] = continuation }
        return stream
    }

    public func send(_ element: Element) {
        let targets = continuations.withLock { Array($0.values) }
        for c in targets { c.yield(element) }
    }

    public func finish() {
        let targets = continuations.withLock { dict -> [AsyncStream<Element>.Continuation] in
            let v = Array(dict.values)
            dict.removeAll()
            return v
        }
        for c in targets { c.finish() }
    }

    public var subscriberCount: Int { continuations.withLock { $0.count } }
}
