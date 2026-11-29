import Foundation
import NexusCore

/// Checks a downloaded program, installer, disk image or archive:
/// - Gatekeeper (`/usr/sbin/spctl --assess`) for disk images, installer packages and apps:
///   notarized and accepted, signed but not accepted, or not signed;
/// - the signer (`/usr/bin/codesign -dv`) for the summary;
/// - ClamAV (`clamscan`) when the user installed it (Homebrew: /opt/homebrew/bin or /usr/local/bin).
/// Read-only: the file is never opened, mounted or run. macOS still checks it when it's opened
/// (every completed download carries the quarantine flag).
struct FileSafetyChecker: FileSafetyChecking {
    static let clamScanCandidates = ["/opt/homebrew/bin/clamscan", "/usr/local/bin/clamscan"]

    func check(fileAt url: URL, kind: FileRiskKind) async -> FileSafetyReport {
        var used: [String] = []
        var verdict = FileSafetyReport.Verdict.notChecked
        var summary = "No check is available for this file type; macOS checks it when you open it."
        let ext = url.pathExtension.lowercased()

        // Gatekeeper: disk images, installer packages, apps.
        let assessment: [String]?
        switch ext {
        case "dmg": assessment = ["-a", "-t", "open", "--context", "context:primary-signature", "-vv", url.path]
        case "pkg", "mpkg": assessment = ["-a", "-t", "install", "-vv", url.path]
        case "app": assessment = ["-a", "-t", "execute", "-vv", url.path]
        default: assessment = nil
        }
        if let args = assessment {
            used.append("Gatekeeper")
            let result = await Self.run("/usr/sbin/spctl", args, timeout: 60)
            let text = result.output.lowercased()
            let signer = await Self.signer(of: url)
            if result.status == 0, text.contains("accepted") {
                verdict = .trusted
                let source = text.contains("notarized") ? "Notarized by Apple" : "Accepted by Gatekeeper"
                summary = [source, signer].compactMap { $0 }.joined(separator: " \u{00b7} ")
            } else if text.contains("no usable signature") || text.contains("not signed") || text.contains("code object is not signed") {
                verdict = .unsigned
                summary = "Not signed: macOS will block it. Open it only if you trust where it came from."
            } else {
                verdict = signer == nil ? .unsigned : .signedNotNotarized
                summary = signer.map { "Signed (\($0)) but not accepted by Gatekeeper (not notarized). Open it only if you trust the developer." }
                    ?? "Not accepted by Gatekeeper. Open it only if you trust where it came from."
            }
        }

        // ClamAV, when installed: any type.
        if let clam = Self.clamScanCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            used.append("ClamAV")
            let result = await Self.run(clam, ["--no-summary", "--infected", "--stdout", url.path], timeout: 600)
            if result.status == 1 {
                let name = result.output.split(separator: ":").dropFirst().joined(separator: ":")
                    .replacingOccurrences(of: "FOUND", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return FileSafetyReport(verdict: .infected,
                                        summary: "ClamAV found a threat\(name.isEmpty ? "" : " (\(name))"). Don't open this file; delete it.",
                                        checkedWith: used)
            }
            if result.status == 0, verdict == .notChecked {
                verdict = .trusted
                summary = "ClamAV found no threat."
            } else if result.status == 0 {
                summary += " \u{00b7} ClamAV found no threat."
            }
        } else if verdict == .notChecked, kind == .archive {
            summary = "Archives aren't checked (install ClamAV to scan them); macOS checks the programs inside when you open them."
        }
        return FileSafetyReport(verdict: verdict, summary: summary, checkedWith: used)
    }

    /// "Developer ID Application: Mozilla Corporation (43AQ936H96)" → "Mozilla Corporation (43AQ936H96)".
    static func signer(of url: URL) async -> String? {
        let result = await run("/usr/bin/codesign", ["-dv", "--verbose=2", url.path], timeout: 30)
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") where line.hasPrefix("Authority=") {
            let value = line.dropFirst("Authority=".count)
            if let colon = value.firstIndex(of: ":") { return String(value[value.index(after: colon)...]).trimmingCharacters(in: .whitespaces) }
            return String(value)
        }
        return nil
    }

    /// Runs a system tool, stdout and stderr together, killed after `timeout` seconds.
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> (status: Int32, output: String) {
        await Task.detached(priority: .utility) { () -> (Int32, String) in
            let box = ProcessBox()
            let process = box.process
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return (-1, "") }
            let killer = DispatchWorkItem { box.terminateIfRunning() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            // Read to the end first (the tool exits once its output is read), then collect the status.
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? nil
            process.waitUntilExit()
            killer.cancel()
            return (process.terminationStatus, String(decoding: (data ?? Data()).prefix(64 << 10), as: UTF8.self))
        }.value
    }
}

/// A `Process` shared with the timeout timer.
private final class ProcessBox: @unchecked Sendable {
    let process = Process()
    func terminateIfRunning() { if process.isRunning { process.terminate() } }
}
