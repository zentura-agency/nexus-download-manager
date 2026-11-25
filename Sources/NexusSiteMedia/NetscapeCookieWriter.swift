import Darwin
import Foundation
import NexusCore

/// Writes the user's site session (a `Cookie` header value) as a Netscape cookie file that yt-dlp
/// reads with `--cookies <path>`.
///
/// - The file lives in `<work>/c/cookies.txt`; the folder is 0700, the file 0600 and created
///   exclusively (`O_EXCL | O_NOFOLLOW`), so nothing else can be planted there.
/// - Each cookie is scoped to the site's own domain(s) with a leading dot (`.youtube.com`; X maps
///   to `.x.com` and `.twitter.com`), path `/`, secure, expiring in two hours.
/// - Names or values containing TAB, CR, LF or NUL are rejected (they would forge file lines).
/// - The caller deletes the file with ``remove(in:)`` on every path (yt-dlp writes the jar back
///   into it). Cookie values never appear in argv or logs.
public enum NetscapeCookieWriter {
    public static let directoryName = "c"
    public static let fileName = "cookies.txt"

    /// `<work>/c/cookies.txt`
    public static func fileURL(in workDirectory: URL) -> URL {
        workDirectory.appendingPathComponent(directoryName, isDirectory: true).appendingPathComponent(fileName)
    }

    /// Parses `name=value; name2=value2`. Throws on control characters; skips empty names.
    public static func parse(cookieHeader: String) throws -> [(name: String, value: String)] {
        var result: [(String, String)] = []
        for part in cookieHeader.split(separator: ";", omittingEmptySubsequences: true) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let pieces = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pieces[0]).trimmingCharacters(in: .whitespaces)
            let value = pieces.count > 1 ? String(pieces[1]).trimmingCharacters(in: .whitespaces) : ""
            for field in [name, value] where field.unicodeScalars.contains(where: { [0x09, 0x0A, 0x0D, 0x00].contains($0.value) }) {
                throw NexusError.invalidArgument("cookie contains a control character")
            }
            guard !name.isEmpty else { continue }
            result.append((name, value))
        }
        return result
    }

    /// The file contents for `cookieHeader` on `site`.
    public static func contents(cookieHeader: String, site: SiteKind, now: Date = Date()) throws -> String {
        let cookies = try parse(cookieHeader: cookieHeader)
        let expiry = Int(now.addingTimeInterval(2 * 3600).timeIntervalSince1970)
        var lines = ["# Netscape HTTP Cookie File", ""]
        for domain in site.cookieDomains {
            for cookie in cookies {
                lines.append([domain, "TRUE", "/", "TRUE", String(expiry), cookie.name, cookie.value].joined(separator: "\t"))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes the cookie file for a run and returns its URL.
    @discardableResult
    public static func write(cookieHeader: String, site: SiteKind, in workDirectory: URL, now: Date = Date()) throws -> URL {
        let text = try contents(cookieHeader: cookieHeader, site: site, now: now)
        let dir = workDirectory.appendingPathComponent(directoryName, isDirectory: true)
        try SiteFiles.makePrivateDirectory(dir)
        let url = dir.appendingPathComponent(fileName)
        // A file left by an interrupted run is removed first; O_EXCL then guarantees a fresh file.
        if unlink(url.path) != 0, errno != ENOENT {
            throw NexusError.fileSystem("Cannot replace the session file: \(String(cString: strerror(errno)))")
        }
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NexusError.fileSystem("Cannot create the session file: \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        _ = fchmod(fd, 0o600)
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                let reason = String(cString: strerror(errno))
                unlink(url.path)
                throw NexusError.fileSystem("Cannot write the session file: \(reason)")
            }
            offset += n
        }
        return url
    }

    /// Deletes the cookie file and its folder (no error when absent).
    public static func remove(in workDirectory: URL) {
        let url = fileURL(in: workDirectory)
        unlink(url.path)
        rmdir(url.deletingLastPathComponent().path)
    }
}
