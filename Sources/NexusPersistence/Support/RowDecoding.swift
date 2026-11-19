import Foundation
import GRDB
import NexusCore

/// Conversions between Core value types and their SQLite representation.
///
/// All accessors throw (never trap) when a stored value has an unexpected type or
/// cannot be mapped, so a corrupted row surfaces as ``NexusError/database(_:)``.
enum DBValue {
    /// Dates are stored as REAL seconds since the Foundation reference date (exact round trip).
    static func date(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate }
    static func optionalDate(_ date: Date?) -> Double? { date?.timeIntervalSinceReferenceDate }

    static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(value)
            guard let text = String(data: data, encoding: .utf8) else {
                throw NexusError.database("JSON encoding produced invalid UTF-8")
            }
            return text
        } catch let error as NexusError {
            throw error
        } catch {
            throw NexusError.invalidArgument("Value cannot be encoded as JSON: \(error.localizedDescription)")
        }
    }

    static func fromJSON<T: Decodable>(_ type: T.Type, _ text: String, table: String, column: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            throw PersistenceErrors.corrupt(table, column, "malformed JSON")
        }
    }
}

extension Row {
    /// Throwing typed accessor (GRDB's subscripts would trap on a type mismatch).
    func value<T: DatabaseValueConvertible>(_ column: String) throws -> T {
        try decode(T.self, forColumn: column)
    }

    func date(_ column: String) throws -> Date {
        Date(timeIntervalSinceReferenceDate: try decode(Double.self, forColumn: column))
    }

    func optionalDate(_ column: String) throws -> Date? {
        try decode(Double?.self, forColumn: column).map(Date.init(timeIntervalSinceReferenceDate:))
    }

    func uuid(_ column: String, table: String) throws -> UUID {
        let text = try decode(String.self, forColumn: column)
        guard let id = UUID(uuidString: text) else { throw PersistenceErrors.corrupt(table, column, "not a UUID") }
        return id
    }

    func optionalUUID(_ column: String, table: String) throws -> UUID? {
        guard let text = try decode(String?.self, forColumn: column) else { return nil }
        guard let id = UUID(uuidString: text) else { throw PersistenceErrors.corrupt(table, column, "not a UUID") }
        return id
    }

    func url(_ column: String, table: String) throws -> URL {
        let text = try decode(String.self, forColumn: column)
        guard let url = URL(string: text) else { throw PersistenceErrors.corrupt(table, column, "not a URL") }
        return url
    }

    func optionalURL(_ column: String, table: String) throws -> URL? {
        guard let text = try decode(String?.self, forColumn: column) else { return nil }
        guard let url = URL(string: text) else { throw PersistenceErrors.corrupt(table, column, "not a URL") }
        return url
    }

    func enumValue<E: RawRepresentable>(_ type: E.Type, _ column: String, table: String) throws -> E
    where E.RawValue: DatabaseValueConvertible {
        let raw = try decode(E.RawValue.self, forColumn: column)
        guard let value = E(rawValue: raw) else {
            throw PersistenceErrors.corrupt(table, column, "unknown value")
        }
        return value
    }

    func json<T: Decodable>(_ type: T.Type, _ column: String, table: String) throws -> T {
        let text = try decode(String.self, forColumn: column)
        return try DBValue.fromJSON(T.self, text, table: table, column: column)
    }
}
