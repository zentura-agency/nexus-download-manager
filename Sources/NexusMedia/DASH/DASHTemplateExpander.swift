import Foundation
import NexusCore

/// `SegmentTemplate` identifier substitution (ISO/IEC 23009-1 §5.3.9.4.4).
///
/// Supports `$RepresentationID$`, `$Number$`, `$Time$`, `$Bandwidth$` with optional
/// `%0<width>d` formatting (e.g. `$Number%05d$`) and the `$$` escape.
public enum DASHTemplateExpander {
    public struct Values: Sendable, Hashable {
        public var representationID: String
        public var bandwidth: Int?
        public var number: Int64?
        public var time: Int64?

        public init(representationID: String, bandwidth: Int? = nil, number: Int64? = nil, time: Int64? = nil) {
            self.representationID = representationID
            self.bandwidth = bandwidth
            self.number = number
            self.time = time
        }
    }

    /// Expands `template`. Throws for unknown identifiers or identifiers without a value.
    public static func expand(_ template: String, values: Values) throws -> String {
        var output = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "$") {
            output += rest[..<open]
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "$") else {
                throw NexusError.invalidArgument("unterminated $ in DASH template")
            }
            let token = rest[afterOpen..<close]
            output += try substitute(token, values: values)
            rest = rest[rest.index(after: close)...]
        }
        output += rest
        return output
    }

    private static func substitute(_ token: Substring, values: Values) throws -> String {
        if token.isEmpty { return "$" }
        let name: Substring
        let format: Substring?
        if let pct = token.firstIndex(of: "%") {
            name = token[..<pct]
            format = token[pct...]
        } else {
            name = token
            format = nil
        }
        switch name {
        case "RepresentationID":
            guard format == nil else { throw NexusError.invalidArgument("format not allowed for $RepresentationID$") }
            return values.representationID
        case "Number":
            guard let n = values.number else { throw NexusError.invalidArgument("$Number$ without value") }
            return try formatted(n, format)
        case "Time":
            guard let t = values.time else { throw NexusError.invalidArgument("$Time$ without value") }
            return try formatted(t, format)
        case "Bandwidth":
            guard let b = values.bandwidth else { throw NexusError.invalidArgument("$Bandwidth$ without value") }
            return try formatted(Int64(b), format)
        default:
            throw NexusError.invalidArgument("unknown DASH template identifier $\(name)$")
        }
    }

    /// Applies a `%0<width>d` / `%<width>d` / `%d` format tag.
    private static func formatted(_ value: Int64, _ format: Substring?) throws -> String {
        let digits = String(value)
        guard let format else { return digits }
        var spec = format.dropFirst() // drop "%"
        guard spec.last == "d" || spec.last == "i" else {
            throw NexusError.invalidArgument("unsupported DASH template format \(format)")
        }
        spec = spec.dropLast()
        let zeroPad = spec.hasPrefix("0")
        if zeroPad { spec = spec.dropFirst() }
        guard spec.isEmpty || spec.allSatisfy(\.isNumber), let width = spec.isEmpty ? 0 : Int(spec), width <= 32 else {
            throw NexusError.invalidArgument("unsupported DASH template format \(format)")
        }
        guard digits.count < width else { return digits }
        let pad = String(repeating: zeroPad ? "0" : " ", count: width - digits.count)
        if value < 0, zeroPad { return "-" + pad + digits.dropFirst() }
        return pad + digits
    }
}
