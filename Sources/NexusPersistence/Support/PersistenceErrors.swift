import Foundation
import GRDB
import NexusCore

/// Maps errors raised by GRDB / SQLite into ``NexusError``.
enum PersistenceErrors {
    /// - `NexusError` values pass through unchanged (domain checks thrown inside transactions).
    /// - Cancellation becomes ``NexusError/cancelled``.
    /// - GRDB `RecordError.recordNotFound` becomes ``NexusError/notFound(_:)``.
    /// - Every other GRDB / SQLite error becomes ``NexusError/database(_:)``.
    static func map(_ error: any Error) -> NexusError {
        if let nexus = error as? NexusError { return nexus }
        if error is CancellationError { return .cancelled }
        if let dbError = error as? DatabaseError {
            if dbError.resultCode == .SQLITE_INTERRUPT { return .cancelled }
            // SQLite messages describe the failing constraint/table, never bound values.
            let message = dbError.message ?? "SQLite error"
            NexusLog.database.error("SQLite error \(dbError.extendedResultCode.rawValue, privacy: .public): \(message, privacy: .public)")
            return .database("\(message) (code \(dbError.extendedResultCode.rawValue))")
        }
        if let recordError = error as? RecordError {
            switch recordError {
            case .recordNotFound(let table, _):
                return .notFound("row in \(table)")
            }
        }
        NexusLog.database.error("Persistence error: \(String(describing: type(of: error)), privacy: .public)")
        return .database(error.localizedDescription)
    }

    /// Builds the error thrown when a stored value cannot be mapped back to a Core model.
    static func corrupt(_ table: String, _ column: String, _ detail: String) -> NexusError {
        NexusLog.database.error("Invalid stored value in \(table, privacy: .public).\(column, privacy: .public)")
        return .database("Invalid value in \(table).\(column): \(detail)")
    }
}
