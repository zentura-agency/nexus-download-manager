import Foundation

/// Parsed HLS attribute list (`KEY=VALUE,KEY="quoted, value",…`).
///
/// Keys are case-normalized to upper case. Quoted string values are unquoted and may contain
/// commas and `=`. Malformed pairs are skipped rather than aborting the whole tag.
public struct HLSAttributeList: Sendable, Hashable {
    public private(set) var values: [String: String] = [:]

    public init(parsing text: Substring) {
        var index = text.startIndex
        let end = text.endIndex
        while index < end {
            // Skip separators and whitespace.
            while index < end, text[index] == "," || text[index] == " " || text[index] == "\t" {
                index = text.index(after: index)
            }
            guard index < end else { break }
            // Key.
            let keyStart = index
            while index < end, text[index] != "=", text[index] != "," {
                index = text.index(after: index)
            }
            let key = text[keyStart..<index].trimmingCharacters(in: .whitespaces).uppercased()
            guard index < end, text[index] == "=" else { continue }
            index = text.index(after: index)
            // Value.
            var value = ""
            if index < end, text[index] == "\"" {
                index = text.index(after: index)
                let valueStart = index
                while index < end, text[index] != "\"" {
                    index = text.index(after: index)
                }
                value = String(text[valueStart..<index])
                if index < end { index = text.index(after: index) }
                // Discard junk between the closing quote and the next comma.
                while index < end, text[index] != "," {
                    index = text.index(after: index)
                }
            } else {
                let valueStart = index
                while index < end, text[index] != "," {
                    index = text.index(after: index)
                }
                value = text[valueStart..<index].trimmingCharacters(in: .whitespaces)
            }
            if !key.isEmpty { values[key] = value }
        }
    }

    public init(parsing text: String) {
        self.init(parsing: Substring(text))
    }

    public subscript(_ key: String) -> String? { values[key.uppercased()] }

    public func integer(_ key: String) -> Int? {
        guard let raw = self[key] else { return nil }
        if let v = Int(raw) { return v }
        if let d = Double(raw), d.isFinite, d >= Double(Int.min), d <= Double(Int.max) { return Int(d) }
        return nil
    }

    public func decimal(_ key: String) -> Double? {
        guard let raw = self[key], let d = Double(raw), d.isFinite else { return nil }
        return d
    }

    /// `YES`/`NO` enumerated values.
    public func flag(_ key: String) -> Bool { self[key]?.uppercased() == "YES" }

    /// `RESOLUTION=1920x1080`.
    public func resolution(_ key: String = "RESOLUTION") -> (width: Int, height: Int)? {
        guard let raw = self[key]?.lowercased() else { return nil }
        let parts = raw.split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else { return nil }
        return (w, h)
    }
}
