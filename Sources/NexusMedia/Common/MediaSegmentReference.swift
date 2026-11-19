import Foundation
import NexusCore

/// A resource (or byte sub-range of a resource) that holds one piece of a media track.
public struct MediaSegmentReference: Sendable, Hashable, Codable {
    public var url: URL
    /// Inclusive byte range within `url`; nil means the whole resource.
    public var byteRange: ByteRange?

    public init(url: URL, byteRange: ByteRange? = nil) {
        self.url = url
        self.byteRange = byteRange
    }
}
