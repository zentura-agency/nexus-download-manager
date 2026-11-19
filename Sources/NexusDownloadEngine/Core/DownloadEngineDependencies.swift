import Foundation
import os
import NexusCore
import NexusNetworking
import NexusFileSystem

/// Everything ``DownloadManager`` needs, injected by the composition root (or tests).
public struct DownloadEngineDependencies: Sendable {
    public var repository: any DownloadRepository
    public var queues: any QueueRepository
    public var history: any HistoryRepository
    public var categories: any CategoryRepository
    public var settings: SettingsService
    public var paths: AppPaths
    /// Keychain in production, ``InMemorySecretStore`` in tests.
    public var secretStore: any SecretStore
    public var hasher: any FileHashing
    /// Handlers for `.hls` / `.dash` downloads (NexusMedia).
    public var mediaHandlers: [any MediaDownloadHandling]
    /// Optional connectivity monitor; failing workers wait for the network instead of burning retries.
    public var reachability: NetworkReachabilityMonitor?
    public var ftpClient: FTPClient
    public var locations: DownloadLocationManager
    public var files: FileManagerService
    /// Builds the HTTP client for the given settings (proxy, timeouts, user agent). Called at start
    /// and whenever network-related settings change.
    public var makeHTTPClient: @Sendable (AppSettings, any SecretStore) -> HTTPClient

    public init(repository: any DownloadRepository, queues: any QueueRepository, history: any HistoryRepository,
                categories: any CategoryRepository, settings: SettingsService, paths: AppPaths,
                secretStore: any SecretStore, hasher: any FileHashing = HashingService(),
                mediaHandlers: [any MediaDownloadHandling] = [], reachability: NetworkReachabilityMonitor? = nil,
                ftpClient: FTPClient = FTPClient(), locations: DownloadLocationManager = DownloadLocationManager(),
                files: FileManagerService = FileManagerService(),
                makeHTTPClient: @escaping @Sendable (AppSettings, any SecretStore) -> HTTPClient = DownloadEngineDependencies.defaultHTTPClient) {
        self.repository = repository
        self.queues = queues
        self.history = history
        self.categories = categories
        self.settings = settings
        self.paths = paths
        self.secretStore = secretStore
        self.hasher = hasher
        self.mediaHandlers = mediaHandlers
        self.reachability = reachability
        self.ftpClient = ftpClient
        self.locations = locations
        self.files = files
        self.makeHTTPClient = makeHTTPClient
    }

    /// Default client: settings-derived timeouts/limits and the configured proxy (password from Keychain).
    @Sendable public static func defaultHTTPClient(settings: AppSettings, secrets: any SecretStore) -> HTTPClient {
        let proxy = ProxyConfiguration.load(settings: settings.downloads.proxy,
                                            authentication: AuthenticationManager(store: secrets))
        return HTTPClient(configuration: HTTPClientConfiguration(settings: settings, proxy: proxy))
    }
}

/// Thread-safe progress cell for transfers that report from non-actor contexts (FTP, media).
final class ProgressBox: Sendable {
    private let state = OSAllocatedUnfairLock<(done: Int64, total: Int64?)>(initialState: (0, nil))
    func set(done: Int64, total: Int64?) { state.withLock { $0 = (done, total) } }
    var value: (done: Int64, total: Int64?) { state.withLock { $0 } }
}

/// Why a running transfer is being stopped (so its task's error path stays silent).
enum StopIntent: Sendable, Equatable {
    case pause, cancel, remove, shutdown, requeue
}

/// Book-keeping for one running download.
struct RunningDownload {
    var task: Task<Void, Never>
    var coordinator: DownloadCoordinator?
    var progress: ProgressBox?
}
