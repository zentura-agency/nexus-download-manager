import Foundation
import NexusCore

/// Validates tracker announce URLs (http, https and udp with a host, at most 2048 characters).
public enum TrackerURLValidator {
    public static let maxLength = 2048
    public static let allowedSchemes: Set<String> = ["http", "https", "udp"]

    /// Returns the parsed URL or throws ``NexusError/invalidURL(_:)`` / ``NexusError/unsupportedScheme(_:)``.
    @discardableResult
    public static func validate(_ string: String) throws -> URL {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NexusError.invalidURL("empty tracker URL") }
        guard trimmed.count <= maxLength else { throw NexusError.invalidURL("tracker URL longer than \(maxLength) characters") }
        guard !trimmed.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespaces.contains($0)
        }) else {
            throw NexusError.invalidURL("tracker URL contains whitespace or control characters")
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            throw NexusError.invalidURL("malformed tracker URL")
        }
        guard allowedSchemes.contains(scheme) else { throw NexusError.unsupportedScheme(scheme) }
        guard let host = url.host, !host.isEmpty else { throw NexusError.invalidURL("tracker URL has no host") }
        if let port = url.port, !(1...65535).contains(port) { throw NexusError.invalidURL("invalid tracker port") }
        if scheme == "udp", url.port == nil { throw NexusError.invalidURL("udp tracker URL needs a port") }
        return url
    }

    /// Non-throwing convenience.
    public static func isValid(_ string: String) -> Bool {
        (try? validate(string)) != nil
    }
}
