import Foundation
import NexusCore

/// The FTP control channel of one session: sends commands and reads (multi-line) replies with
/// timeouts. Arguments are validated against CR/LF/NUL (command injection); the `PASS` argument
/// is never logged.
actor FTPControlConnection {
    let host: String
    let port: UInt16
    let timeout: TimeInterval
    private let channel: NWConnectionChannel
    private var parser = FTPReplyParser()

    init(host: String, port: UInt16, timeout: TimeInterval) {
        self.host = host
        self.port = port
        self.timeout = timeout
        self.channel = NWConnectionChannel(host: host, port: port)
    }

    /// Connects and reads the `220` greeting.
    func open() async throws {
        try await channel.open(timeout: timeout)
        var greeting = try await readReply()
        while greeting.isPreliminary { greeting = try await readReply() } // 120 "ready in n minutes"
        guard greeting.code == 220 else { throw greeting.error(context: "connect") }
    }

    /// Reads the next reply.
    func readReply() async throws -> FTPReply {
        while true {
            if let reply = try parser.next() { return reply }
            let channel = self.channel
            guard let data = try await withDeadline(timeout, { try await channel.receive(maximumLength: 16 * 1024) }) else {
                throw NexusError.network("FTP control connection closed", retryable: true)
            }
            try parser.append(data)
        }
    }

    /// Sends `verb argument` and returns the first reply.
    func send(_ verb: String, _ argument: String? = nil) async throws -> FTPReply {
        var line = verb
        if let argument {
            guard !argument.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
                throw NexusError.invalidArgument("FTP argument contains control characters")
            }
            line += " " + argument
        }
        let logged = verb == "PASS" ? "PASS <redacted>" : (verb == "USER" ? "USER <redacted>" : line)
        NexusLog.network.debug("FTP > \(logged, privacy: .private)")
        try await channel.send(Data((line + "\r\n").utf8))
        let reply = try await readReply()
        NexusLog.network.debug("FTP < \(reply.code, privacy: .public)")
        return reply
    }

    /// USER/PASS login (anonymous by default).
    func login(user: String, password: String) async throws {
        let userReply = try await send("USER", user)
        switch userReply.code {
        case 230:
            return
        case 331, 332:
            let passReply = try await send("PASS", password)
            guard passReply.code == 230 || passReply.code == 202 else { throw passReply.error(context: "login") }
        default:
            throw userReply.error(context: "login")
        }
    }

    /// Best-effort `QUIT`, then closes the connection.
    func quit() async {
        _ = try? await withDeadline(min(timeout, 5)) { [self] in try await self.send("QUIT") }
        channel.close()
    }

    func close() {
        channel.close()
    }
}
