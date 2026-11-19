import Foundation

/// Human-readable formatting helpers (locale-aware, no shared mutable formatters).
public enum Formatting {
    public static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    public static func bytes(_ value: Int64?) -> String {
        guard let v = value else { return "—" }
        return bytes(v)
    }

    public static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    public static func duration(_ seconds: TimeInterval?) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "—" }
        if s < 1 { return "< 1s" }
        let total = Int(s.rounded())
        let d = total / 86_400, h = (total % 86_400) / 3600, m = (total % 3600) / 60, sec = total % 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(sec)s" }
        return "\(sec)s"
    }

    public static func percent(_ fraction: Double?) -> String {
        guard let f = fraction, f.isFinite else { return "—" }
        return String(format: "%.1f%%", min(100, max(0, f * 100)))
    }

    public static func ratio(_ value: Double) -> String {
        guard value.isFinite else { return "∞" }
        return String(format: "%.2f", value)
    }

    /// Parses "1.5 MB", "500k", "2M", "0" into bytes (binary multiples). Returns nil if invalid.
    public static func parseByteCount(_ text: String) -> Int64? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "/s", with: "")
        guard !t.isEmpty else { return nil }
        let kib = 1024.0, mib = kib * 1024, gib = mib * 1024, tib = gib * 1024
        let units: [(String, Double)] = [("tb", tib), ("gb", gib), ("mb", mib), ("kb", kib),
                                         ("t", tib), ("g", gib), ("m", mib), ("k", kib), ("b", 1)]
        for (suffix, mult) in units where t.hasSuffix(suffix) {
            let num = t.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            guard let v = Double(num), v >= 0 else { return nil }
            return Int64(v * mult)
        }
        guard let v = Double(t), v >= 0 else { return nil }
        return Int64(v)
    }
}
