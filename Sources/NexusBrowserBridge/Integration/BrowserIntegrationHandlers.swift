import Foundation
import NexusCore

/// Callbacks into the app, supplied by the composition root.
///
/// Requests reaching these handlers have passed validation and ``CapturePolicy``.
/// Use ``BrowserDownloadRequest/makeNewDownloadRequest(destinationDirectory:startImmediately:)``
/// to build the engine request.
public struct BrowserIntegrationHandlers: Sendable {
    /// Creates one download; return its id, or an error (the browser then keeps the download).
    public var onDownload: @Sendable (BrowserDownloadRequest) async -> Result<UUID, NexusError>
    /// Creates several downloads ("Download all links", multi-URL links).
    public var onBatch: @Sendable ([BrowserDownloadRequest]) async -> Result<[UUID], NexusError>
    /// Brings the app's main window to the front.
    public var onOpenApp: @Sendable () async -> Void

    public init(onDownload: @escaping @Sendable (BrowserDownloadRequest) async -> Result<UUID, NexusError>,
                onBatch: @escaping @Sendable ([BrowserDownloadRequest]) async -> Result<[UUID], NexusError>,
                onOpenApp: @escaping @Sendable () async -> Void) {
        self.onDownload = onDownload
        self.onBatch = onBatch
        self.onOpenApp = onOpenApp
    }
}

/// Bounded, de-duplicated list of detected media, most recent first.
struct DetectedMediaStore: Sendable {
    let capacity: Int
    private(set) var items: [MediaCandidate] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// Inserts candidates (re-reported URLs move to the front). Returns true when the list changed.
    @discardableResult
    mutating func insert(_ candidates: [MediaCandidate]) -> Bool {
        guard !candidates.isEmpty else { return false }
        var seen = Set<String>()
        var next: [MediaCandidate] = []
        for c in candidates where seen.insert(c.id).inserted { next.append(c) }
        next.append(contentsOf: items.filter { !seen.contains($0.id) })
        if next.count > capacity { next.removeLast(next.count - capacity) }
        let changed = next != items
        items = next
        return changed
    }

    mutating func clear() { items.removeAll() }
}
