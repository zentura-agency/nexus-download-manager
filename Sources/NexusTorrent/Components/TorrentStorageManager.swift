import Foundation
import NexusCore

/// On-disk blobs for torrents: `<torrentsDirectory>/<infohash>.torrent` (metadata) and
/// `<infohash>.resume` (fast-resume), plus the session state file. Files are written
/// atomically with owner-only permissions (0600) inside a 0700 directory.
struct TorrentStorageManager: Sendable {
    let directory: URL

    init(paths: AppPaths) {
        directory = paths.torrentsDirectory
    }

    var sessionStateURL: URL { directory.appendingPathComponent("session.state") }

    /// Creates the torrents directory (0700).
    func prepare() throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            throw NexusError.fileSystem("Cannot create \(directory.path): \(error.localizedDescription)")
        }
    }

    func metadataURL(for infoHash: String) throws -> URL {
        try directory.appendingPathComponent("\(Self.validated(infoHash)).torrent")
    }

    func resumeURL(for infoHash: String) throws -> URL {
        try directory.appendingPathComponent("\(Self.validated(infoHash)).resume")
    }

    /// Info-hashes are lowercase hex (40 or 64 chars); anything else is rejected so a hash
    /// can never be used to escape the directory.
    static func validated(_ infoHash: String) throws -> String {
        let ok = (infoHash.count == 40 || infoHash.count == 64)
            && infoHash.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdef").contains($0) }
        guard ok else { throw NexusError.invalidArgument("invalid info-hash") }
        return infoHash
    }

    /// Atomic write (temp file + rename) with 0600 permissions.
    func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw NexusError.fileSystem("Cannot write \(temp.lastPathComponent)")
        }
        guard rename(temp.path, url.path) == 0 else {
            let code = errno
            try? fm.removeItem(at: temp)
            throw NexusError.fileSystem("Cannot replace \(url.lastPathComponent): \(String(cString: strerror(code)))")
        }
    }

    func read(_ url: URL) -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Deletes the metadata and resume blobs of a torrent (missing files are ignored).
    func removeBlobs(for infoHash: String) {
        for url in [try? metadataURL(for: infoHash), try? resumeURL(for: infoHash)].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
