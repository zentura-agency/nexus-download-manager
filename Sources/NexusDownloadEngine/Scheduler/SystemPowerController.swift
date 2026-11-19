import Foundation
import NexusCore

/// Performs power actions after a scheduled queue finishes. Injected so tests never sleep the Mac.
public protocol SystemPowerController: Sendable {
    func sleep() async throws
    func shutDown() async throws
}

/// Real implementation: asks System Events through `osascript`. macOS prompts the user once
/// for Automation permission; System Events' "shut down" still lets apps cancel (unsaved work).
public struct AppleScriptPowerController: SystemPowerController {
    public init() {}

    public func sleep() async throws {
        try await run("tell application \"System Events\" to sleep")
    }

    public func shutDown() async throws {
        try await run("tell application \"System Events\" to shut down")
    }

    private func run(_ script: String) async throws {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardError = pipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw NexusError.unsupported("System Events refused the request: \(message.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }.value
    }
}

/// Time source for the scheduler (tests inject a manual clock).
public protocol SchedulerClock: Sendable {
    func now() -> Date
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemSchedulerClock: SchedulerClock {
    public init() {}
    public func now() -> Date { Date() }
    public func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}
