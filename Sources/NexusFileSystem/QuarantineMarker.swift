import Foundation
import Darwin
import NexusCore

/// Marks downloaded files with `com.apple.quarantine`, like browsers do, so macOS Gatekeeper
/// checks downloaded apps, installers and scripts before they first open.
///
/// Format: `<flags>;<hex unix time>;<agent name>;<event UUID>` with flags `0081`
/// (downloaded, user-approved download). Nexus never opens or executes downloaded files itself.
public enum QuarantineMarker {
    public static let attributeName = "com.apple.quarantine"
    public static let agentName = "Nexus Download Manager"

    /// Adds the quarantine attribute (no-op when already present). Errors are returned, not thrown,
    /// because a filesystem that doesn't support extended attributes must not fail the download.
    @discardableResult
    public static func mark(_ url: URL, date: Date = Date()) -> Bool {
        if value(of: url) != nil { return true }
        let stamp = String(format: "%08x", UInt64(max(0, date.timeIntervalSince1970)))
        let value = "0081;\(stamp);\(agentName);\(UUID().uuidString)"
        let ok = value.withCString { ptr in
            setxattr(url.path, attributeName, ptr, strlen(ptr), 0, XATTR_NOFOLLOW) == 0
        }
        if !ok {
            NexusLog.filesystem.notice("Could not set quarantine attribute (errno \(errno, privacy: .public))")
        }
        return ok
    }

    /// Current quarantine attribute value, if any.
    public static func value(of url: URL) -> String? {
        let size = getxattr(url.path, attributeName, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = getxattr(url.path, attributeName, &buffer, size, 0, XATTR_NOFOLLOW)
        guard read > 0 else { return nil }
        return String(decoding: buffer.prefix(read), as: UTF8.self)
    }
}
