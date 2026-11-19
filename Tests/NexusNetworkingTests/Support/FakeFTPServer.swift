import Foundation
import Network
import NexusTestSupport
import os

/// Tiny RFC 959 server for tests: USER/PASS, TYPE, SIZE, EPSV/PASV, REST, RETR, QUIT,
/// bound to 127.0.0.1 on ephemeral ports (control and data).
final class FakeFTPServer: Sendable {
    struct Options: Sendable {
        var supportsEPSV = true
        var supportsSize = true
        var supportsREST = true
        /// When set, only these credentials are accepted (otherwise anyone may log in).
        var requiredUser: String?
        var requiredPassword: String?
        var multilineGreeting = true
        /// Throttle for RETR data (bytes per second).
        var bytesPerSecond: Int?
    }

    private struct State: Sendable {
        var listener: NWListener?
        var port: UInt16 = 0
        var commands: [String] = []
        var connections: [NWConnection] = []
    }

    let options: Options
    let files: [String: Data]
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "test.ftp.server", attributes: .concurrent)

    init(files: [String: Data], options: Options = Options()) {
        self.files = files
        self.options = options
    }

    var port: UInt16 { state.withLock { $0.port } }
    /// Commands received (PASS arguments are redacted).
    var commands: [String] { state.withLock { $0.commands } }

    func url(_ path: String, user: String? = nil, password: String? = nil) -> URL {
        var auth = ""
        if let user { auth = user + (password.map { ":" + $0 } ?? "") + "@" }
        return URL(string: "ftp://\(auth)127.0.0.1:\(port)\(path)")!
    }

    func start() async throws {
        let listener = try Self.makeListener()
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.state.withLock { $0.connections.append(connection) }
            let io = AsyncNWConnection(connection: connection)
            Task { await self.session(io) }
        }
        let port = try await Self.startListener(listener, queue: queue)
        state.withLock {
            $0.listener = listener
            $0.port = port
        }
    }

    func stop() {
        let (l, c) = state.withLock { s -> (NWListener?, [NWConnection]) in
            let r = (s.listener, s.connections)
            s.listener = nil
            s.connections = []
            return r
        }
        l?.cancel()
        c.forEach { $0.cancel() }
    }

    // MARK: Session

    private func session(_ io: AsyncNWConnection) async {
        defer { io.cancel() }
        do {
            try await io.start()
            if options.multilineGreeting {
                try await io.send("220-Welcome to the Nexus test FTP server\r\n220-Second line\r\n220 Ready\r\n")
            } else {
                try await io.send("220 Ready\r\n")
            }
            var buffer = Data()
            var user = ""
            var restOffset = 0
            var dataListener: DataListener?
            while true {
                guard let line = try await readLine(io, buffer: &buffer) else { return }
                let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                let verb = String(parts.first ?? "").uppercased()
                let arg = parts.count > 1 ? String(parts[1]) : ""
                state.withLock { $0.commands.append(verb == "PASS" ? "PASS ***" : line) }
                switch verb {
                case "USER":
                    user = arg
                    try await io.send("331 Password required\r\n")
                case "PASS":
                    if let ru = options.requiredUser, ru != user || options.requiredPassword != arg {
                        try await io.send("530 Login incorrect\r\n")
                    } else {
                        try await io.send("230 Logged in\r\n")
                    }
                case "TYPE":
                    try await io.send("200 Type set\r\n")
                case "SIZE":
                    if options.supportsSize, let data = files[arg] {
                        try await io.send("213 \(data.count)\r\n")
                    } else {
                        try await io.send(options.supportsSize ? "550 No such file\r\n" : "502 Not implemented\r\n")
                    }
                case "EPSV":
                    guard options.supportsEPSV else {
                        try await io.send("502 EPSV not implemented\r\n")
                        continue
                    }
                    let dl = try await DataListener.start()
                    dataListener = dl
                    try await io.send("229 Entering Extended Passive Mode (|||\(dl.port)|)\r\n")
                case "PASV":
                    let dl = try await DataListener.start()
                    dataListener = dl
                    // Deliberately advertise a bogus address: the client must use the control host.
                    try await io.send("227 Entering Passive Mode (10,255,255,1,\(dl.port / 256),\(dl.port % 256))\r\n")
                case "REST":
                    if options.supportsREST, let n = Int(arg), n >= 0 {
                        restOffset = n
                        try await io.send("350 Restarting at \(n)\r\n")
                    } else {
                        try await io.send("502 REST not implemented\r\n")
                    }
                case "RETR":
                    guard let data = files[arg] else {
                        try await io.send("550 No such file\r\n")
                        continue
                    }
                    guard let dl = dataListener else {
                        try await io.send("425 Use PASV first\r\n")
                        continue
                    }
                    try await io.send("150 Opening BINARY mode data connection\r\n")
                    let dataConn = try await dl.accept()
                    let start = min(restOffset, data.count)
                    try await sendData(data.subdata(in: start..<data.count), on: dataConn)
                    dataConn.cancel()
                    dl.stop()
                    dataListener = nil
                    restOffset = 0
                    try await io.send("226 Transfer complete\r\n")
                case "QUIT":
                    try await io.send("221 Bye\r\n")
                    return
                default:
                    try await io.send("502 Command not implemented\r\n")
                }
            }
        } catch {
            return
        }
    }

    private func sendData(_ data: Data, on conn: AsyncNWConnection) async throws {
        let chunk = 64 * 1024
        var sent = 0
        let clock = ContinuousClock()
        let started = clock.now
        while sent < data.count {
            let n = min(chunk, data.count - sent)
            try await conn.send(data.subdata(in: sent..<(sent + n)))
            sent += n
            if let bps = options.bytesPerSecond {
                let due = started + .milliseconds(Int64(Double(sent) / Double(bps) * 1000))
                if due > clock.now { try await Task.sleep(until: due, clock: clock) }
            }
        }
    }

    private func readLine(_ io: AsyncNWConnection, buffer: inout Data) async throws -> String? {
        while true {
            if let lf = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                var line = buffer.subdata(in: buffer.startIndex..<lf)
                buffer.removeSubrange(buffer.startIndex...lf)
                if line.last == UInt8(ascii: "\r") { line.removeLast() }
                return String(decoding: line, as: UTF8.self)
            }
            guard let more = try await io.receive() else { return nil }
            buffer.append(more)
        }
    }

    // MARK: Listener helpers

    static func makeListener() throws -> NWListener {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        return try NWListener(using: params)
    }

    static func startListener(_ listener: NWListener, queue: DispatchQueue) async throws -> UInt16 {
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { cont.resume() }
                case .failed(let e), .waiting(let e): if once.claim() { cont.resume(throwing: e) }
                case .cancelled: if once.claim() { cont.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return listener.port?.rawValue ?? 0
    }
}

/// One-shot passive data listener.
final class DataListener: Sendable {
    private struct State: Sendable {
        var pending: NWConnection?
        var waiter: CheckedContinuation<NWConnection, any Error>?
    }
    private let listener: NWListener
    private let state = OSAllocatedUnfairLock(initialState: State())
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() async throws -> DataListener {
        let listener = try FakeFTPServer.makeListener()
        let box = OSAllocatedUnfairLock<DataListener?>(initialState: nil)
        let early = OSAllocatedUnfairLock<[NWConnection]>(initialState: [])
        listener.newConnectionHandler = { conn in
            if let dl = box.withLock({ $0 }) { dl.deliver(conn) } else { early.withLock { $0.append(conn) } }
        }
        let port = try await FakeFTPServer.startListener(listener, queue: DispatchQueue(label: "test.ftp.data"))
        let dl = DataListener(listener: listener, port: port)
        box.withLock { $0 = dl }
        for c in early.withLock({ $0 }) { dl.deliver(c) }
        return dl
    }

    private func deliver(_ conn: NWConnection) {
        let waiter = state.withLock { s -> CheckedContinuation<NWConnection, any Error>? in
            if let w = s.waiter { s.waiter = nil; return w }
            s.pending = conn
            return nil
        }
        waiter?.resume(returning: conn)
    }

    func accept() async throws -> AsyncNWConnection {
        let conn: NWConnection = try await withCheckedThrowingContinuation { cont in
            let ready = state.withLock { s -> NWConnection? in
                if let p = s.pending { s.pending = nil; return p }
                s.waiter = cont
                return nil
            }
            if let ready { cont.resume(returning: ready) }
        }
        let io = AsyncNWConnection(connection: conn)
        try await io.start()
        return io
    }

    func stop() {
        listener.cancel()
    }
}
