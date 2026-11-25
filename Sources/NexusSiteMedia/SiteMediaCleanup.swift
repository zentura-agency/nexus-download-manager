import Foundation
import NexusCore

/// Removes what an interrupted site run (crash, force quit, power loss) may have left behind:
/// page-reading folders (`resolve-*`) and cookie files (`media-*/c/`) under Nexus's Temp folder.
/// Cookie files hold raw session values, so they must not outlive the run that needed them.
public enum SiteMediaCleanup {
    /// Call once at launch, before any site run starts. Returns the number of items removed.
    @discardableResult
    public static func sweep(temporaryRoot: URL) -> Int {
        let fm = FileManager.default
        var removed = 0
        // Keep the Temp folder (partial downloads, cookie files) out of Time Machine backups.
        var root = temporaryRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        guard let entries = try? fm.contentsOfDirectory(atPath: temporaryRoot.path) else { return 0 }
        for name in entries {
            let entry = temporaryRoot.appendingPathComponent(name)
            if name.hasPrefix("resolve-") {
                if (try? fm.removeItem(at: entry)) != nil { removed += 1 }
            } else if name.hasPrefix("media-") {
                let cookies = entry.appendingPathComponent(NetscapeCookieWriter.directoryName, isDirectory: true)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: cookies.path, isDirectory: &isDir), isDir.boolValue,
                   (try? fm.removeItem(at: cookies)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }
}
