import Foundation
import NexusCore

/// Verifies completed downloads against an expected size and/or SHA-256.
public struct FileIntegrityService: Sendable {
    public let hasher: any FileHashing

    public init(hasher: any FileHashing = HashingService()) {
        self.hasher = hasher
    }

    /// Normalizes a user-supplied SHA-256 (trims, lowercases; accepts an optional `sha256:` prefix).
    /// Returns nil unless the result is exactly 64 hex digits.
    public static func normalizedSHA256(_ value: String) -> String? {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if v.hasPrefix("sha256:") { v.removeFirst(7) }
        guard v.count == 64, v.allSatisfy({ $0.isHexDigit }) else { return nil }
        return v
    }

    /// Checks the file size. Throws ``NexusError/sizeMismatch(expected:actual:)``.
    public func verifySize(of url: URL, expected: Int64) throws {
        let actual = try Self.fileSize(url)
        guard actual == expected else { throw NexusError.sizeMismatch(expected: expected, actual: actual) }
    }

    /// Verifies size (when given) and hash (when given; case-insensitive hex) and returns the
    /// computed lowercase SHA-256 (always computed).
    /// - Throws: ``NexusError/sizeMismatch(expected:actual:)``,
    ///   ``NexusError/checksumMismatch(expected:actual:)``, or
    ///   ``NexusError/invalidArgument(_:)`` for a malformed expected hash.
    @discardableResult
    public func verify(fileAt url: URL, expectedSHA256: String?, expectedSize: Int64?,
                       progress: (@Sendable (Int64) -> Void)? = nil) async throws -> String {
        var expectedHash: String?
        if let raw = expectedSHA256, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let normalized = Self.normalizedSHA256(raw) else {
                throw NexusError.invalidArgument("expected SHA-256 must be 64 hexadecimal characters")
            }
            expectedHash = normalized
        }
        if let size = expectedSize { try verifySize(of: url, expected: size) }
        let actual = try await hasher.sha256(of: url, progress: progress)
        if let expectedHash, expectedHash != actual.lowercased() {
            throw NexusError.checksumMismatch(expected: expectedHash, actual: actual)
        }
        return actual
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        var st = stat()
        guard stat(url.path, &st) == 0 else { throw POSIX.error("stat", path: url.path) }
        return Int64(st.st_size)
    }
}
