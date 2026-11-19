import Foundation
import NexusCore

/// URL resolution and validation rules for manifests and media segments.
enum MediaURLPolicy {
    /// Resolves a (possibly relative) URI reference from a manifest against `base`.
    static func resolve(_ reference: String, against base: URL) throws -> URL {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 * 1024 else {
            throw NexusError.invalidURL("empty or oversized URI in manifest")
        }
        if let url = URL(string: trimmed, relativeTo: base)?.absoluteURL {
            return url
        }
        let allowed = CharacterSet.urlFragmentAllowed
            .union(.urlQueryAllowed)
            .union(.urlPathAllowed)
            .union(CharacterSet(charactersIn: "%#"))
        if let escaped = trimmed.addingPercentEncoding(withAllowedCharacters: allowed),
           let url = URL(string: escaped, relativeTo: base)?.absoluteURL {
            return url
        }
        throw NexusError.invalidURL("unresolvable URI in manifest")
    }

    /// Accepts only http/https URLs with a valid host (segments and manifests never use other schemes).
    static func validateNetworkURL(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw NexusError.unsupportedScheme(url.scheme ?? "")
        }
        try URLValidator.validate(url)
    }
}
