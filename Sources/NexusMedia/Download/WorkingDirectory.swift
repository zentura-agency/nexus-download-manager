import CryptoKit
import Foundation
import NexusCore

/// Prepares the engine-provided working directory for a (possibly resumed) segmented download.
///
/// A signature of the segment plan (paths and byte ranges, query strings excluded so that rotating
/// CDN tokens do not defeat resume) is stored in `plan.sig`. When the plan changed since the
/// previous attempt, stale segment files are removed so that they are never mixed into the output.
enum WorkingDirectory {
    static let signatureFile = "plan.sig"

    static func prepare(_ directory: URL, jobs: [SegmentJob]) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            throw NexusError.fileSystem("Cannot create working directory: \(error.localizedDescription)")
        }
        let signature = planSignature(jobs)
        let sigURL = directory.appendingPathComponent(signatureFile)
        let previous = (try? Data(contentsOf: sigURL)).flatMap { String(data: $0, encoding: .utf8) }
        if previous != signature {
            if previous != nil {
                NexusLog.media.info("Segment plan changed; discarding previously downloaded segments")
            }
            let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasSuffix(".seg") || name.contains(".seg.") {
                try? fm.removeItem(at: directory.appendingPathComponent(name))
            }
            do {
                try Data(signature.utf8).write(to: sigURL, options: .atomic)
            } catch {
                throw NexusError.fileSystem("Cannot write to working directory: \(error.localizedDescription)")
            }
        }
    }

    static func planSignature(_ jobs: [SegmentJob]) -> String {
        var hasher = SHA256()
        for job in jobs {
            var comps = URLComponents(url: job.url, resolvingAgainstBaseURL: false)
            comps?.query = nil
            comps?.fragment = nil
            let stable = comps?.string ?? job.url.path
            let range = job.byteRange.map { "\($0.start)-\($0.end)" } ?? "-"
            hasher.update(data: Data("\(job.fileName)|\(stable)|\(range)\n".utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
