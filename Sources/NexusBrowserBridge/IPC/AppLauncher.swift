import Foundation
import NexusCore

/// Starts the Nexus app when the IPC socket is not reachable.
public protocol AppLaunching: Sendable {
    func launchApp() throws
}

/// Launches the app in the background with `/usr/bin/open -g -b <bundle id>`.
public struct SystemAppLauncher: AppLaunching {
    public let bundleIdentifier: String

    public init(bundleIdentifier: String = AppPaths.bundleIdentifier) {
        self.bundleIdentifier = bundleIdentifier
    }

    public func launchApp() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", "-b", bundleIdentifier]
        // Never inherit stdout: in the native host it carries the framed protocol.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw NexusError.ipc("cannot launch the app: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NexusError.ipc("open exited with status \(process.terminationStatus)")
        }
    }
}
