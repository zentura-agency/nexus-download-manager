import Foundation
import NexusCore
import os

/// FTP client configuration.
public struct FTPClientConfiguration: Sendable, Hashable {
    /// Connect / control-reply timeout.
    public var timeout: TimeInterval
    /// Maximum idle time on the data connection.
    public var dataTimeout: TimeInterval
    /// Password sent for anonymous logins.
    public var anonymousPassword: String
    public var bufferLimits: StreamBufferLimits

    public init(timeout: TimeInterval = 30, dataTimeout: TimeInterval = 60,
                anonymousPassword: String = "anonymous@", bufferLimits: StreamBufferLimits = .default) {
        self.timeout = max(1, timeout)
        self.dataTimeout = max(1, dataTimeout)
        self.anonymousPassword = anonymousPassword
        self.bufferLimits = bufferLimits
    }
}

/// An active `RETR` transfer. Its ``body`` delivers the file bytes starting at ``offset``.
public final class FTPTransfer: Sendable {
    public let url: URL
    /// File size reported by `SIZE` (nil when the server does not support it).
    public let totalSize: Int64?
    /// Resume offset that was accepted by the server (`REST`).
    public let offset: Int64
    /// File bytes (iterate once). Throws on transfer errors; completes after the server's `226`.
    public let body: ByteChunkStream
    private let pump: Task<Void, Never>

    init(url: URL, totalSize: Int64?, offset: Int64, body: ByteChunkStream, pump: Task<Void, Never>) {
        self.url = url
        self.totalSize = totalSize
        self.offset = offset
        self.body = body
        self.pump = pump
    }

    /// Aborts the transfer and closes both connections.
    public func cancel() {
        pump.cancel()
    }
}

/// Minimal RFC 959 FTP client on Network.framework.
///
/// - Passive mode only: `EPSV`, falling back to `PASV`. The data connection always goes to the
///   control connection's host (the address in a `PASV` reply is ignored).
/// - Binary transfers (`TYPE I`), `SIZE` for the total, `REST <offset>` for resume.
/// - **One control + one data connection per download**: FTP has no byte ranges with an end,
///   so FTP downloads are never segmented. The engine should treat ``FTPTransfer`` like a single
///   HTTP connection and resume with a new ``retrieve(url:offset:credentials:bufferLimits:)``.
/// - Credentials: explicit, else from the URL user-info, else anonymous.
public final class FTPClient: Sendable {
    public let configuration: FTPClientConfiguration

    public init(configuration: FTPClientConfiguration = FTPClientConfiguration()) {
        self.configuration = configuration
    }

    /// Connects, logs in and returns the file's metadata (size via `SIZE`, resume support via
    /// `REST 0`). ``RemoteResourceInfo/statusCode`` carries the FTP reply code of `SIZE`
    /// (213 on success).
    public func probe(url: URL, credentials: HTTPCredentials? = nil) async throws -> RemoteResourceInfo {
        let target = try Self.target(for: url)
        let control = FTPControlConnection(host: target.host, port: target.port, timeout: configuration.timeout)
        do {
            try await control.open()
            let creds = resolvedCredentials(url: url, explicit: credentials)
            try await control.login(user: creds.user, password: creds.password)
            let type = try await control.send("TYPE", "I")
            guard type.isCompletion else { throw type.error(context: "TYPE I") }
            let sizeReply = try await control.send("SIZE", target.path)
            if sizeReply.code == 550 { throw sizeReply.error(context: "SIZE") }
            let size = sizeReply.code == 213 ? Int64(sizeReply.message.trimmingCharacters(in: .whitespaces)) : nil
            let rest = try await control.send("REST", "0")
            await control.quit()
            let name = FilenameSanitizer.fileName(from: target.cleanURL)
            return RemoteResourceInfo(finalURL: target.cleanURL, statusCode: sizeReply.code, contentLength: size,
                                      acceptsRanges: rest.code == 350, etag: nil, lastModified: nil,
                                      mimeType: nil, suggestedFileName: name)
        } catch {
            await control.close()
            throw NexusError.wrap(error)
        }
    }

    /// Starts downloading `url` from `offset`. Returns once the server accepted `RETR`
    /// (so missing files and login failures throw here); bytes then flow through
    /// ``FTPTransfer/body`` with backpressure (the data socket is not read while the consumer is
    /// behind).
    /// - Throws: ``NexusError/rangeNotSupported`` when `offset > 0` and `REST` is refused,
    ///   ``NexusError/notFound(_:)`` for 550, ``NexusError/network(_:retryable:)`` otherwise.
    public func retrieve(url: URL, offset: Int64 = 0, credentials: HTTPCredentials? = nil,
                         bufferLimits: StreamBufferLimits? = nil) async throws -> FTPTransfer {
        guard offset >= 0 else { throw NexusError.invalidArgument("negative FTP offset") }
        let target = try Self.target(for: url)
        let control = FTPControlConnection(host: target.host, port: target.port, timeout: configuration.timeout)
        var dataChannel: NWConnectionChannel?
        do {
            try await control.open()
            let creds = resolvedCredentials(url: url, explicit: credentials)
            try await control.login(user: creds.user, password: creds.password)
            let type = try await control.send("TYPE", "I")
            guard type.isCompletion else { throw type.error(context: "TYPE I") }
            let sizeReply = try await control.send("SIZE", target.path)
            let size = sizeReply.code == 213 ? Int64(sizeReply.message.trimmingCharacters(in: .whitespaces)) : nil
            if let size, offset > size { throw NexusError.invalidArgument("offset \(offset) beyond file size \(size)") }

            let dataPort = try await passivePort(control)
            let channel = NWConnectionChannel(host: target.host, port: dataPort)
            dataChannel = channel
            try await channel.open(timeout: configuration.timeout)

            if offset > 0 {
                let rest = try await control.send("REST", String(offset))
                guard rest.code == 350 else { throw NexusError.rangeNotSupported }
            }
            let retr = try await control.send("RETR", target.path)
            guard retr.isPreliminary || retr.isCompletion else { throw retr.error(context: "RETR") }

            let expected = size.map { $0 - offset }
            return makeTransfer(target: target, control: control, data: channel, size: size, offset: offset,
                                expectedBytes: expected, alreadyComplete: retr.isCompletion,
                                limits: bufferLimits ?? configuration.bufferLimits)
        } catch {
            dataChannel?.close()
            await control.close()
            throw NexusError.wrap(error)
        }
    }

    // MARK: Internals

    private func passivePort(_ control: FTPControlConnection) async throws -> UInt16 {
        let epsv = try await control.send("EPSV")
        if epsv.code == 229, let port = FTPPassiveReply.epsvPort(epsv) { return port }
        let pasv = try await control.send("PASV")
        guard pasv.code == 227, let port = FTPPassiveReply.pasvPort(pasv) else {
            throw pasv.error(context: "PASV")
        }
        return port
    }

    private func makeTransfer(target: Target, control: FTPControlConnection, data: NWConnectionChannel,
                              size: Int64?, offset: Int64, expectedBytes: Int64?, alreadyComplete: Bool,
                              limits: StreamBufferLimits) -> FTPTransfer {
        let pumpBox = PumpBox()
        let (body, producer) = ByteChunkStream.make(limits: limits) { cancelled in
            if cancelled { pumpBox.cancel() }
        }
        let dataTimeout = configuration.dataTimeout
        let pump = Task {
            do {
                var received: Int64 = 0
                while true {
                    guard let chunk = try await withDeadline(dataTimeout, {
                        try await data.receive(maximumLength: 256 * 1024)
                    }) else { break }
                    received += Int64(chunk.count)
                    await producer.send(chunk)
                    try Task.checkCancellation()
                }
                data.close()
                if !alreadyComplete {
                    var final = try await control.readReply()
                    while final.isPreliminary { final = try await control.readReply() }
                    guard final.isCompletion else { throw final.error(context: "RETR") }
                }
                if let expectedBytes, received != expectedBytes {
                    throw NexusError.network("FTP transfer incomplete: \(received) of \(expectedBytes) bytes", retryable: true)
                }
                producer.finish()
                await control.quit()
            } catch {
                data.close()
                producer.finish(throwing: Task.isCancelled ? NexusError.cancelled : error)
                await control.close()
            }
        }
        pumpBox.set(pump)
        return FTPTransfer(url: target.cleanURL, totalSize: size, offset: offset, body: body, pump: pump)
    }

    private func resolvedCredentials(url: URL, explicit: HTTPCredentials?) -> HTTPCredentials {
        if let explicit, !explicit.user.isEmpty { return explicit }
        let (_, user, password) = URLValidator.extractCredentials(url)
        if let user, !user.isEmpty {
            return HTTPCredentials(user: user.removingPercentEncoding ?? user,
                                   password: (password?.removingPercentEncoding ?? password) ?? "")
        }
        return HTTPCredentials(user: "anonymous", password: configuration.anonymousPassword)
    }

    struct Target: Sendable {
        var host: String
        var port: UInt16
        /// Decoded absolute path sent with SIZE/RETR.
        var path: String
        /// URL without credentials.
        var cleanURL: URL
    }

    /// Validates an `ftp://` URL and extracts host, port and file path.
    static func target(for url: URL) throws -> Target {
        try URLValidator.validate(url)
        guard url.scheme?.lowercased() == "ftp" else { throw NexusError.unsupportedScheme(url.scheme ?? "") }
        guard let host = url.host, !host.isEmpty else { throw NexusError.invalidURL("missing host") }
        let port = UInt16(exactly: url.port ?? 21) ?? 21
        var path = url.path
        if let semicolon = path.range(of: ";type=", options: [.caseInsensitive, .backwards]) {
            path = String(path[..<semicolon.lowerBound])
        }
        guard !path.isEmpty, path != "/", !path.hasSuffix("/"), !url.hasDirectoryPath else {
            throw NexusError.invalidURL("FTP URL does not name a file")
        }
        guard !path.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
            throw NexusError.pathTraversal("control characters in FTP path")
        }
        let components = path.split(separator: "/")
        guard !components.contains(where: { $0 == ".." }) else { throw NexusError.pathTraversal(path) }
        return Target(host: host, port: port, path: path, cleanURL: URLValidator.extractCredentials(url).0)
    }
}

/// Late-bound handle to the pump task for the stream termination handler.
/// If the consumer went away before the task was attached, the task is cancelled on `set`.
private final class PumpBox: Sendable {
    private struct State { var task: Task<Void, Never>?; var cancelled = false }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func set(_ t: Task<Void, Never>) {
        let cancelNow = state.withLock { s -> Bool in
            s.task = t
            return s.cancelled
        }
        if cancelNow { t.cancel() }
    }

    func cancel() {
        let t = state.withLock { s -> Task<Void, Never>? in
            s.cancelled = true
            return s.task
        }
        t?.cancel()
    }
}
