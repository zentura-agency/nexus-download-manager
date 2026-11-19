import Foundation

/// Parser for ISO 8601 durations as used by DASH (`PT1H2M3.5S`, `P1DT12H`, `P0Y0M0DT0H3M30.000S`).
///
/// Years and months are approximated as 365 and 30 days (MPDs practically never use them).
public enum ISO8601Duration {
    /// Seconds represented by `text`, or nil when malformed or negative.
    public static func seconds(from text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard s.hasPrefix("P"), s.count > 1 else { return nil }
        var total = 0.0
        var inTime = false
        var number = ""
        var sawComponent = false
        for ch in s.dropFirst() {
            if ch.isNumber || ch == "." || ch == "," {
                number.append(ch == "," ? "." : ch)
                continue
            }
            if ch == "T" {
                guard !inTime, number.isEmpty else { return nil }
                inTime = true
                continue
            }
            guard let value = Double(number), value.isFinite, value >= 0 else { return nil }
            number = ""
            let multiplier: Double
            switch (ch, inTime) {
            case ("Y", false): multiplier = 365 * 86_400
            case ("M", false): multiplier = 30 * 86_400
            case ("W", false): multiplier = 7 * 86_400
            case ("D", false): multiplier = 86_400
            case ("H", true): multiplier = 3_600
            case ("M", true): multiplier = 60
            case ("S", true): multiplier = 1
            default: return nil
            }
            total += value * multiplier
            sawComponent = true
        }
        guard number.isEmpty, sawComponent, total.isFinite else { return nil }
        return total
    }
}
