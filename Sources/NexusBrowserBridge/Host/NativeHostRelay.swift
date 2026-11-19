import Darwin
import Foundation
import NexusCore

/// The `nexus-native-host` main loop: reads framed messages from the browser (stdin),
/// forwards each to the app over IPC and writes the framed response (stdout).
///
/// - Nothing but protocol frames is ever written to the output descriptor.
/// - When the app cannot be reached the relay answers `rejected` / `app-unavailable`, so
///   the extension leaves the download to the browser.
/// - The app is launched only for user-initiated requests (`openApp`, `downloadBatch`,
///   explicit `download`); automatic captures, pings and config polls never start it.
public struct NativeHostRelay: Sendable {
    public let client: IPCClient
    public let inputFD: Int32
    public let outputFD: Int32

    public init(client: IPCClient, inputFD: Int32 = STDIN_FILENO, outputFD: Int32 = STDOUT_FILENO) {
        self.client = client
        self.inputFD = inputFD
        self.outputFD = outputFD
    }

    /// Runs until end of input. Returns the process exit status (0 on clean EOF).
    public func run() -> Int32 {
        var reader = NativeMessageReader(fileDescriptor: inputFD)
        let writer = NativeMessageWriter(fileDescriptor: outputFD)
        while true {
            let request: Data
            do {
                guard let message = try reader.next() else {
                    NexusLog.browser.info("Native host: input closed")
                    return 0
                }
                request = message
            } catch {
                NexusLog.browser.error("Native host: invalid input frame: \(String(describing: error), privacy: .public)")
                return 1
            }
            let response = forward(request)
            do {
                try writer.write(response)
            } catch NativeMessagingError.messageTooLarge {
                NexusLog.browser.error("Native host: app response too large")
                let fallback = Self.errorResponse(for: request, message: "response too large")
                do { try writer.write(fallback) } catch { return 1 }
            } catch {
                NexusLog.browser.error("Native host: cannot write response: \(String(describing: error), privacy: .public)")
                return 1
            }
        }
    }

    /// Forwards one request, mapping any IPC failure to an `app-unavailable` rejection.
    public func forward(_ request: Data) -> Data {
        let launch = Self.shouldLaunchApp(for: request)
        do {
            return try client.sendSync(request, launchIfNeeded: launch)
        } catch {
            NexusLog.browser.notice("Native host: app unavailable: \(String(describing: error), privacy: .public)")
            return Self.unavailableResponse(for: request)
        }
    }

    private struct Peek: Decodable {
        var type: String?
        var requestId: String?
        var explicit: Bool?
    }

    private static func peek(_ request: Data) -> Peek? {
        try? JSONDecoder().decode(Peek.self, from: request)
    }

    /// Whether this request justifies launching the app.
    public static func shouldLaunchApp(for request: Data) -> Bool {
        guard let p = peek(request), let type = p.type.flatMap(BrowserMessageType.init(rawValue:)) else { return false }
        switch type {
        case .openApp, .downloadBatch: return true
        case .download: return p.explicit == true
        case .ping, .getConfig, .media: return false
        }
    }

    /// Echoed correlation id, only when it passes validation.
    private static func requestID(of request: Data) -> String? {
        guard let raw = peek(request)?.requestId else { return nil }
        return try? BrowserMessageValidator.validatedRequestID(raw)
    }

    public static func unavailableResponse(for request: Data) -> Data {
        BrowserResponseMessage(requestId: requestID(of: request),
                               response: .rejected(reason: .appUnavailable, message: "Nexus Download Manager is not running"))
            .encodedOrFallback()
    }

    static func errorResponse(for request: Data, message: String) -> Data {
        BrowserResponseMessage(requestId: requestID(of: request), response: .error(message: message)).encodedOrFallback()
    }
}
