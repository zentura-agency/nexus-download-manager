import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``BrowserIntegrationRepository`` (one row per browser).
public final class GRDBBrowserIntegrationRepository: BrowserIntegrationRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    /// States in ``BrowserKind/allCases`` order.
    public func fetchAll() async throws -> [BrowserIntegrationState] {
        let states = try await database.read { db in
            try BrowserIntegrationRecord.fetchAll(db).map(\.state)
        }
        let order = Dictionary(uniqueKeysWithValues: BrowserKind.allCases.enumerated().map { ($1, $0) })
        return states.sorted { (order[$0.browser] ?? Int.max) < (order[$1.browser] ?? Int.max) }
    }

    /// Inserts or replaces the row for `state.browser`.
    public func save(_ state: BrowserIntegrationState) async throws {
        try await database.write { db in
            try BrowserIntegrationRecord(state).upsert(db)
        }
    }
}
