import Foundation
import NexusCore

/// Stable JSON representation of ``SeedingPolicy`` stored in `torrents.seeding_policy`:
/// `{"mode":"useGlobal"}`, `{"mode":"unlimited"}`, `{"mode":"noSeeding"}` or
/// `{"mode":"custom","ratio":1.5,"minutes":60}` (absent keys = no limit).
///
/// The format is owned by the persistence layer so it does not depend on Swift's
/// synthesized enum coding.
struct SeedingPolicyDTO: Codable, Equatable {
    var mode: String
    var ratio: Double?
    var minutes: Int?

    init(_ policy: SeedingPolicy) throws {
        switch policy {
        case .useGlobal: mode = "useGlobal"
        case .unlimited: mode = "unlimited"
        case .noSeeding: mode = "noSeeding"
        case .custom(let ratio, let minutes):
            if let ratio, !ratio.isFinite || ratio < 0 {
                throw NexusError.invalidArgument("Seeding ratio must be a finite, non-negative number")
            }
            if let minutes, minutes < 0 {
                throw NexusError.invalidArgument("Seeding time limit must not be negative")
            }
            mode = "custom"
            self.ratio = ratio
            self.minutes = minutes
        }
    }

    var policy: SeedingPolicy? {
        switch mode {
        case "useGlobal": return .useGlobal
        case "unlimited": return .unlimited
        case "noSeeding": return .noSeeding
        case "custom": return .custom(ratio: ratio, minutes: minutes)
        default: return nil
        }
    }

    static func encode(_ policy: SeedingPolicy) throws -> String {
        try DBValue.json(SeedingPolicyDTO(policy))
    }

    static func decode(_ text: String) throws -> SeedingPolicy {
        let dto = try DBValue.fromJSON(SeedingPolicyDTO.self, text, table: DatabaseSchema.Table.torrents, column: "seeding_policy")
        guard let policy = dto.policy else {
            throw PersistenceErrors.corrupt(DatabaseSchema.Table.torrents, "seeding_policy", "unknown mode")
        }
        return policy
    }
}
