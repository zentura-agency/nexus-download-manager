import Foundation

/// Parsed HTTP/1.x request line and headers (test server only).
struct HTTPRequestHead: Sendable {
    var method: String
    /// Request target path without the query string.
    var path: String
    var version: String
    /// Header fields keyed by lowercased name (last value wins).
    var headers: [String: String]

    static let terminator = Data("\r\n\r\n".utf8)

    /// Parses a request head (everything before the blank line).
    static func parse(_ data: Data) -> HTTPRequestHead? {
        let text = String(decoding: data, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count == 3 else { return nil }
        let target = String(requestLine[1])
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target
        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return HTTPRequestHead(method: String(requestLine[0]).uppercased(), path: path,
                               version: String(requestLine[2]), headers: headers)
    }

    /// Whether the client asked to keep the connection open after this request.
    var wantsKeepAlive: Bool {
        let connection = headers["connection"]?.lowercased() ?? ""
        if version == "HTTP/1.0" { return connection.contains("keep-alive") }
        return !connection.contains("close")
    }

    /// Parses a single `bytes=` range against `length`. Returns nil when absent/unparseable
    /// (treated as "no range"), `.unsatisfiable` when outside the resource.
    static func parseRange(_ header: String, length: Int) -> RangeResult? {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = trimmed.dropFirst(6)
        guard !spec.contains(",") else { return nil } // multi-range not supported → full body
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let first = parts[0].trimmingCharacters(in: .whitespaces)
        let second = parts[1].trimmingCharacters(in: .whitespaces)
        if first.isEmpty {
            guard let suffix = Int(second), suffix > 0 else { return nil }
            guard length > 0 else { return .unsatisfiable }
            return .range(max(0, length - suffix), length - 1)
        }
        guard let start = Int(first), start >= 0 else { return nil }
        if start >= length { return .unsatisfiable }
        if second.isEmpty { return .range(start, length - 1) }
        guard let end = Int(second), end >= start else { return nil }
        return .range(start, min(end, length - 1))
    }

    enum RangeResult: Equatable {
        case range(Int, Int)
        case unsatisfiable
    }
}
