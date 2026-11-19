import Foundation

/// Owns the in-memory copy of ``AppSettings`` and persists every change.
/// Subscribers receive the full settings value after each successful update.
public actor SettingsService {
    private let repository: any SettingsRepository
    private var cached: AppSettings
    private let broadcaster = EventBroadcaster<AppSettings>()

    public init(repository: any SettingsRepository, initial: AppSettings = .default) {
        self.repository = repository
        self.cached = initial.sanitized()
    }

    /// Loads settings from storage (defaults for missing keys).
    @discardableResult
    public func load() async throws -> AppSettings {
        cached = try await repository.load().sanitized()
        broadcaster.send(cached)
        return cached
    }

    public var current: AppSettings { cached }

    /// Applies `mutate`, sanitizes, persists and broadcasts. Returns the stored value.
    @discardableResult
    public func update(_ mutate: @Sendable (inout AppSettings) -> Void) async throws -> AppSettings {
        var next = cached
        mutate(&next)
        next = next.sanitized()
        guard next != cached else { return cached }
        try await repository.save(next)
        cached = next
        broadcaster.send(next)
        return next
    }

    /// Replaces all settings.
    @discardableResult
    public func replace(with settings: AppSettings) async throws -> AppSettings {
        try await update { $0 = settings }
    }

    public nonisolated func changes() -> AsyncStream<AppSettings> {
        broadcaster.stream(bufferingNewest: 8)
    }

    /// Effective default download directory.
    public func defaultDownloadDirectory() -> String {
        let d = cached.general.defaultDownloadDirectory
        return d.isEmpty ? AppPaths.defaultDownloadsDirectory.path : d
    }
}

/// In-memory repository for previews and tests.
public actor InMemorySettingsRepository: SettingsRepository {
    private var stored: AppSettings
    public init(_ settings: AppSettings = .default) { stored = settings }
    public func load() async throws -> AppSettings { stored }
    public func save(_ settings: AppSettings) async throws { stored = settings }
}
