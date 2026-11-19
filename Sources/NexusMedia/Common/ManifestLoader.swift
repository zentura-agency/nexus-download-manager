import Foundation
import NexusCore

/// A fetched manifest body.
struct LoadedManifest: Sendable {
    var data: Data
    var text: String
    /// URL after redirects; relative manifest URIs resolve against it.
    var finalURL: URL
    var mimeType: String?
}

/// Fetches HLS playlists and DASH MPDs with a strict size bound.
struct ManifestLoader: Sendable {
    let fetcher: any HTTPFetching
    var maxBytes: Int = MediaLimits.maxManifestBytes

    func load(_ url: URL, headers: [HTTPHeader]) async throws -> LoadedManifest {
        try MediaURLPolicy.validateNetworkURL(url)
        try Task.checkCancellation()
        let (data, response) = try await fetcher.fetchData(url, headers: headers, maxBytes: maxBytes)
        guard (200..<300).contains(response.statusCode) else {
            throw NexusError.httpStatus(response.statusCode)
        }
        guard data.count <= maxBytes else {
            throw NexusError.unsupported("manifest larger than \(maxBytes / (1024 * 1024)) MiB")
        }
        let finalURL = response.url ?? url
        try MediaURLPolicy.validateNetworkURL(finalURL)
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return LoadedManifest(data: data, text: text, finalURL: finalURL, mimeType: response.mimeType)
    }
}
