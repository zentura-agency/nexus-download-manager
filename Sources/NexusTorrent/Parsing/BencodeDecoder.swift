import Foundation
import NexusCore

/// A decoded bencode value. Every node remembers the byte range it occupies in the
/// input so callers can hash the raw bytes of a sub-dictionary (the `info` dict).
public indirect enum BencodeValue: Sendable, Hashable {
    case integer(Int64)
    case bytes(Data)
    case list([BencodeNode])
    /// Entries in input order (keys are raw byte strings).
    case dictionary([(key: Data, value: BencodeNode)])

    public static func == (lhs: BencodeValue, rhs: BencodeValue) -> Bool {
        switch (lhs, rhs) {
        case let (.integer(a), .integer(b)): return a == b
        case let (.bytes(a), .bytes(b)): return a == b
        case let (.list(a), .list(b)): return a == b
        case let (.dictionary(a), .dictionary(b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .integer(let v): hasher.combine(0); hasher.combine(v)
        case .bytes(let d): hasher.combine(1); hasher.combine(d)
        case .list(let l): hasher.combine(2); hasher.combine(l)
        case .dictionary(let d):
            hasher.combine(3)
            for entry in d { hasher.combine(entry.key); hasher.combine(entry.value) }
        }
    }
}

/// A bencode value plus its byte range in the source buffer.
public struct BencodeNode: Sendable, Hashable {
    public let value: BencodeValue
    /// Range of bytes (offsets into the decoded buffer) covering this value.
    public let range: Range<Int>

    /// Looks up a dictionary key (UTF-8). Returns nil for non-dictionaries.
    public subscript(key: String) -> BencodeNode? {
        guard case .dictionary(let entries) = value else { return nil }
        let k = Data(key.utf8)
        return entries.first(where: { $0.key == k })?.value
    }

    public var integer: Int64? {
        if case .integer(let v) = value { return v }
        return nil
    }

    public var bytes: Data? {
        if case .bytes(let d) = value { return d }
        return nil
    }

    /// UTF-8 string value (nil when not a byte string or not valid UTF-8).
    public var string: String? {
        guard let d = bytes else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public var list: [BencodeNode]? {
        if case .list(let l) = value { return l }
        return nil
    }

    public var dictionary: [(key: Data, value: BencodeNode)]? {
        if case .dictionary(let d) = value { return d }
        return nil
    }
}

/// Strict, bounded bencode decoder for untrusted input.
///
/// Limits: total input size, nesting depth, number of tokens, and string lengths that
/// must fit in the remaining input. Integers must be canonical (no leading zeros, no "-0")
/// and fit in `Int64`. Trailing bytes after the root value are rejected.
public struct BencodeDecoder: Sendable {
    public struct Limits: Sendable, Hashable {
        public var maxInputBytes: Int
        public var maxDepth: Int
        public var maxTokens: Int
        public init(maxInputBytes: Int = 10 * 1024 * 1024, maxDepth: Int = 64, maxTokens: Int = 4_000_000) {
            self.maxInputBytes = maxInputBytes
            self.maxDepth = maxDepth
            self.maxTokens = maxTokens
        }
    }

    public let limits: Limits

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    /// Decodes exactly one value spanning the whole buffer.
    public func decode(_ data: Data) throws -> BencodeNode {
        guard data.count <= limits.maxInputBytes else {
            throw NexusError.invalidTorrent("input exceeds \(limits.maxInputBytes) bytes")
        }
        guard !data.isEmpty else { throw NexusError.invalidTorrent("empty input") }
        let bytes = [UInt8](data)
        var state = State(bytes: bytes, limits: limits)
        let node = try state.parseValue(depth: 0)
        guard state.pos == bytes.count else { throw NexusError.invalidTorrent("trailing data after bencode value") }
        return node
    }

    private struct State {
        let bytes: [UInt8]
        let limits: Limits
        var pos = 0
        var tokens = 0

        init(bytes: [UInt8], limits: Limits) {
            self.bytes = bytes
            self.limits = limits
        }

        mutating func parseValue(depth: Int) throws -> BencodeNode {
            guard depth < limits.maxDepth else { throw NexusError.invalidTorrent("nesting deeper than \(limits.maxDepth)") }
            tokens += 1
            guard tokens <= limits.maxTokens else { throw NexusError.invalidTorrent("too many bencode tokens") }
            guard pos < bytes.count else { throw NexusError.invalidTorrent("unexpected end of input") }
            let start = pos
            switch bytes[pos] {
            case UInt8(ascii: "i"):
                pos += 1
                let v = try parseInteger(terminator: UInt8(ascii: "e"))
                return BencodeNode(value: .integer(v), range: start..<pos)
            case UInt8(ascii: "l"):
                pos += 1
                var items: [BencodeNode] = []
                while true {
                    guard pos < bytes.count else { throw NexusError.invalidTorrent("unterminated list") }
                    if bytes[pos] == UInt8(ascii: "e") { pos += 1; break }
                    items.append(try parseValue(depth: depth + 1))
                }
                return BencodeNode(value: .list(items), range: start..<pos)
            case UInt8(ascii: "d"):
                pos += 1
                var entries: [(key: Data, value: BencodeNode)] = []
                while true {
                    guard pos < bytes.count else { throw NexusError.invalidTorrent("unterminated dictionary") }
                    if bytes[pos] == UInt8(ascii: "e") { pos += 1; break }
                    guard bytes[pos] >= UInt8(ascii: "0"), bytes[pos] <= UInt8(ascii: "9") else {
                        throw NexusError.invalidTorrent("dictionary key is not a string")
                    }
                    let key = try parseString()
                    let value = try parseValue(depth: depth + 1)
                    entries.append((key: key, value: value))
                }
                return BencodeNode(value: .dictionary(entries), range: start..<pos)
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                let s = try parseString()
                return BencodeNode(value: .bytes(s), range: start..<pos)
            default:
                throw NexusError.invalidTorrent("unexpected byte \(bytes[pos]) at offset \(pos)")
            }
        }

        /// Parses digits up to `terminator` (consumed). Canonical decimal only.
        mutating func parseInteger(terminator: UInt8) throws -> Int64 {
            var negative = false
            if pos < bytes.count, bytes[pos] == UInt8(ascii: "-") {
                negative = true
                pos += 1
            }
            let digitsStart = pos
            var value: Int64 = 0
            while pos < bytes.count, bytes[pos] != terminator {
                let b = bytes[pos]
                guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else {
                    throw NexusError.invalidTorrent("invalid digit in integer")
                }
                guard pos - digitsStart < 19 else { throw NexusError.invalidTorrent("integer too large") }
                let (m, o1) = value.multipliedReportingOverflow(by: 10)
                let (a, o2) = m.addingReportingOverflow(Int64(b - UInt8(ascii: "0")))
                guard !o1, !o2 else { throw NexusError.invalidTorrent("integer overflow") }
                value = a
                pos += 1
            }
            guard pos < bytes.count else { throw NexusError.invalidTorrent("unterminated integer") }
            let count = pos - digitsStart
            guard count > 0 else { throw NexusError.invalidTorrent("empty integer") }
            if count > 1, bytes[digitsStart] == UInt8(ascii: "0") { throw NexusError.invalidTorrent("leading zero in integer") }
            if negative, value == 0 { throw NexusError.invalidTorrent("negative zero") }
            pos += 1  // terminator
            return negative ? -value : value
        }

        mutating func parseString() throws -> Data {
            let length = try parseInteger(terminator: UInt8(ascii: ":"))
            guard length >= 0 else { throw NexusError.invalidTorrent("negative string length") }
            let remaining = bytes.count - pos
            guard length <= Int64(remaining) else {
                throw NexusError.invalidTorrent("string length \(length) exceeds remaining input")
            }
            let n = Int(length)
            let d = Data(bytes[pos..<(pos + n)])
            pos += n
            return d
        }
    }
}
