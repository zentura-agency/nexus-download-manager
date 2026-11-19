import Foundation
import NexusCore

/// One FTP server reply (RFC 959 §4.2), possibly multi-line.
public struct FTPReply: Sendable, Hashable, CustomStringConvertible {
    /// Three-digit reply code.
    public var code: Int
    /// Text lines without the code prefix.
    public var lines: [String]

    public init(code: Int, lines: [String]) {
        self.code = code
        self.lines = lines
    }

    public var message: String { lines.joined(separator: "\n") }
    /// 1xx
    public var isPreliminary: Bool { (100..<200).contains(code) }
    /// 2xx
    public var isCompletion: Bool { (200..<300).contains(code) }
    /// 3xx
    public var isIntermediate: Bool { (300..<400).contains(code) }
    /// 4xx — transient failure.
    public var isTransientFailure: Bool { (400..<500).contains(code) }

    public var description: String { "\(code) \(lines.first ?? "")" }

    /// Maps a failure reply to ``NexusError``.
    func error(context: String) -> NexusError {
        let text = "\(context): FTP \(code) \(lines.first ?? "")"
        switch code {
        case 421, 425, 426, 450, 451, 452:
            return .network(text, retryable: true)
        case 530, 532:
            return .network("\(context): FTP login failed (\(code))", retryable: false)
        case 550:
            return .notFound(text)
        default:
            return .network(text, retryable: isTransientFailure)
        }
    }
}

/// Incremental parser for FTP control-channel replies.
///
/// Multi-line replies start with `ddd-` and end with a line starting `ddd ` (same code).
/// Lines may end with CRLF or LF. Input is bounded to protect against hostile servers.
struct FTPReplyParser: Sendable {
    static let maxBufferedBytes = 64 * 1024
    static let maxLines = 1000

    private var buffer = Data()
    private var pendingCode: Int?
    private var pendingLines: [String] = []

    mutating func append(_ data: Data) throws {
        buffer.append(data)
        guard buffer.count <= Self.maxBufferedBytes else {
            throw NexusError.network("FTP reply too long", retryable: false)
        }
    }

    /// Returns the next complete reply, or nil when more input is needed.
    mutating func next() throws -> FTPReply? {
        while let line = takeLine() {
            if let code = pendingCode {
                if line.count >= 4, Self.code(of: line) == code, line[line.index(line.startIndex, offsetBy: 3)] == " " {
                    pendingLines.append(String(line.dropFirst(4)))
                    let reply = FTPReply(code: code, lines: pendingLines)
                    pendingCode = nil
                    pendingLines = []
                    return reply
                }
                pendingLines.append(line)
                guard pendingLines.count <= Self.maxLines else {
                    throw NexusError.network("FTP multi-line reply too long", retryable: false)
                }
                continue
            }
            guard let code = Self.code(of: line) else {
                throw NexusError.network("Malformed FTP reply", retryable: false)
            }
            if line.count == 3 { return FTPReply(code: code, lines: [""]) }
            let sep = line[line.index(line.startIndex, offsetBy: 3)]
            let text = String(line.dropFirst(4))
            switch sep {
            case " ":
                return FTPReply(code: code, lines: [text])
            case "-":
                pendingCode = code
                pendingLines = [text]
            default:
                throw NexusError.network("Malformed FTP reply", retryable: false)
            }
        }
        return nil
    }

    private mutating func takeLine() -> String? {
        guard let lf = buffer.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        var lineData = buffer.subdata(in: buffer.startIndex..<lf)
        buffer.removeSubrange(buffer.startIndex...lf)
        if lineData.last == UInt8(ascii: "\r") { lineData.removeLast() }
        return String(decoding: lineData, as: UTF8.self)
    }

    private static func code(of line: String) -> Int? {
        guard line.count >= 3 else { return nil }
        let digits = line.prefix(3)
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let c = Int(digits), (100...599).contains(c) else { return nil }
        return c
    }
}

/// Parsers for passive-mode replies.
enum FTPPassiveReply {
    /// `229 Entering Extended Passive Mode (|||6446|)` → 6446.
    static func epsvPort(_ reply: FTPReply) -> UInt16? {
        let text = reply.message
        guard let open = text.firstIndex(of: "("), let close = text[open...].firstIndex(of: ")") else { return nil }
        let inner = text[text.index(after: open)..<close]
        guard let delimiter = inner.first else { return nil }
        let fields = inner.split(separator: delimiter, omittingEmptySubsequences: false)
        guard fields.count >= 4, let port = UInt16(fields[3]), port > 0 else { return nil }
        return port
    }

    /// `227 Entering Passive Mode (h1,h2,h3,h4,p1,p2)` → p1*256+p2. The advertised address is
    /// deliberately ignored (the control connection's host is used instead) to prevent FTP
    /// bounce / SSRF via a hostile server.
    static func pasvPort(_ reply: FTPReply) -> UInt16? {
        let text = reply.message
        let digitsAndCommas = text.split(whereSeparator: { !($0.isNumber || $0 == ",") })
        for candidate in digitsAndCommas {
            let parts = candidate.split(separator: ",").compactMap { Int($0) }
            guard parts.count == 6, parts.allSatisfy({ (0...255).contains($0) }) else { continue }
            let port = parts[4] * 256 + parts[5]
            guard port > 0 else { return nil }
            return UInt16(port)
        }
        return nil
    }
}
