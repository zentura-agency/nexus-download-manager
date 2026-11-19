import Foundation
import NexusCore

/// Runs `SettingsService.update` calls one at a time, in the order they were requested.
///
/// `SettingsService.update` awaits `repository.save` before it stores the new value, so two
/// overlapping updates (for example two toggles flipped quickly) can both start from the same cached
/// value and the later save silently drops the earlier change. Chaining every UI write behind the
/// previous one keeps each update based on the result of the one before it.
@MainActor
final class SerialSettingsWriter {
    private var tail: Task<Void, Never>?

    /// Applies `mutate` after all previously requested updates finished; returns the stored value.
    func update(_ service: SettingsService,
                _ mutate: @escaping @Sendable (inout AppSettings) -> Void) async throws -> AppSettings {
        let previous = tail
        let work = Task { () throws -> AppSettings in
            await previous?.value
            return try await service.update(mutate)
        }
        tail = Task { _ = await work.result }
        return try await work.value
    }
}
