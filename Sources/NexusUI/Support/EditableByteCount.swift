import Foundation
import NexusCore

/// Text for byte counts in editable fields that round-trips exactly through
/// `Formatting.parseByteCount` (binary multiples), unlike the rounded display format.
enum EditableByteCount {
    static func text(for bytes: Int64) -> String {
        guard bytes > 0 else { return "0" }
        if bytes % (1 << 30) == 0 { return "\(bytes >> 30) GB" }
        if bytes % (1 << 20) == 0 { return "\(bytes >> 20) MB" }
        if bytes % (1 << 10) == 0 { return "\(bytes >> 10) KB" }
        return "\(bytes)"
    }
}
