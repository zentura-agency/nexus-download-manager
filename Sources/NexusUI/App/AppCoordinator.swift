import Foundation
import Observation
import NexusCore

/// Values pre-filled into the Add Download sheet.
struct AddDownloadPrefill: Hashable, Sendable {
    var url: String = ""
    var referrer: URL?
    var fileName: String?
    /// Extra request headers from a browser capture (User-Agent, Accept-Language…).
    var headers: [HTTPHeader] = []
    /// Cookie header from a browser capture (handed to the engine, which stores it in the Keychain).
    var cookies: String?
    var source: DownloadSource = .manual
    /// Probe the URL as soon as the form opens (browser captures).
    var probeOnOpen = false
    /// A taken-over browser download: never reject it as a duplicate.
    var allowDuplicate = false
}

/// Sources pre-filled into the Add Torrent sheet.
struct AddTorrentPrefill: Hashable, Sendable {
    var magnet: String?
    var files: [URL] = []
}

/// Sheets presented over the main window. One sheet is visible at a time; requests made while
/// a sheet is showing are queued and presented after it is dismissed.
enum ActiveSheet: Identifiable, Hashable {
    case addDownload(AddDownloadPrefill)
    case batchAdd(String)
    case media(MediaCandidate)
    case addTorrent(AddTorrentPrefill)
    case torrentFileSelection(torrentID: UUID, metadata: TorrentMetadataInfo)
    case renameDownload(UUID)
    case downloadSpeedLimit([UUID])
    case torrentLimits(UUID)
    case seedingPolicy(UUID)
    case addTrackers(UUID)
    case categoryEditor(DownloadCategory?)
    case queueEditor(DownloadQueueInfo?)
    case scheduleEditor(DownloadSchedule?)

    var id: String {
        switch self {
        case .addDownload(let p): return "addDownload|\(p.url)"
        case .batchAdd: return "batchAdd"
        case .media(let c): return "media|\(c.id)"
        case .addTorrent(let p): return "addTorrent|\(p.magnet ?? "")|\(p.files.map(\.path).joined(separator: ","))"
        case .torrentFileSelection(let id, _): return "fileSelection|\(id)"
        case .renameDownload(let id): return "rename|\(id)"
        case .downloadSpeedLimit(let ids): return "speedLimit|\(ids.map(\.uuidString).joined(separator: ","))"
        case .torrentLimits(let id): return "torrentLimits|\(id)"
        case .seedingPolicy(let id): return "seeding|\(id)"
        case .addTrackers(let id): return "trackers|\(id)"
        case .categoryEditor(let c): return "category|\(c?.id ?? 0)"
        case .queueEditor(let q): return "queue|\(q?.id ?? 0)"
        case .scheduleEditor(let s): return "schedule|\(s?.id ?? 0)"
        }
    }
}

/// Optional action button on a banner.
enum BannerAction: Equatable, Sendable {
    case addDownload(URL)

    var title: String {
        switch self {
        case .addDownload: return "Download…"
        }
    }
}

/// Non-blocking message shown at the bottom of the main window.
struct BannerMessage: Identifiable, Equatable, Sendable {
    enum Style: Sendable { case error, info, success }
    let id = UUID()
    var title: String
    var message: String
    var style: Style
    var action: BannerAction?
}

/// A destructive removal awaiting confirmation.
struct DeletionRequest: Identifiable, Equatable {
    enum Target: Equatable {
        case downloads([UUID])
        case torrents([UUID])
    }
    let id = UUID()
    var target: Target
    var deleteFiles: Bool
    var title: String
    var message: String
}

/// Navigation and presentation state of the main window (selection, sheets, banners, dialogs).
@MainActor @Observable
final class AppCoordinator {
    var selection: SidebarItem? = .dashboard
    var sheet: ActiveSheet?
    private(set) var queuedSheets: [ActiveSheet] = []
    private(set) var banners: [BannerMessage] = []
    var showDownloadInspector = false
    var downloadSelection: Set<UUID> = []
    var torrentSelection: Set<UUID> = []
    var pendingDeletion: DeletionRequest?
    /// Maximum number of banners kept on screen.
    let maxBanners = 3
    /// Seconds before a banner dismisses itself (nil keeps banners until dismissed).
    var bannerLifetime: Duration? = .seconds(8)

    /// Presents `sheet`, or queues it if another sheet is visible.
    func present(_ sheet: ActiveSheet) {
        if self.sheet == nil {
            self.sheet = sheet
        } else if self.sheet != sheet, !queuedSheets.contains(sheet) {
            queuedSheets.append(sheet)
        }
    }

    /// Dismisses the current sheet.
    func dismissSheet() {
        sheet = nil
    }

    /// Called by the sheet's `onDismiss`; presents the next queued sheet.
    func sheetDidDismiss() {
        guard sheet == nil, !queuedSheets.isEmpty else { return }
        sheet = queuedSheets.removeFirst()
    }

    /// Logs `error` and shows a non-blocking error banner.
    func report(_ error: any Error, context: String) {
        let nexus = NexusError.wrap(error)
        if case .cancelled = nexus { return }
        let message = nexus.errorDescription ?? error.localizedDescription
        NexusLog.ui.error("\(context, privacy: .public) failed: \(message, privacy: .private)")
        show(BannerMessage(title: context, message: message, style: .error))
    }

    /// Shows an informational banner.
    func inform(_ title: String, _ message: String, style: BannerMessage.Style = .info) {
        show(BannerMessage(title: title, message: message, style: style))
    }

    /// Shows an informational banner with an action button.
    func offer(title: String, message: String, action: BannerAction) {
        show(BannerMessage(title: title, message: message, style: .info, action: action))
    }

    func dismissBanner(_ id: UUID) {
        banners.removeAll { $0.id == id }
    }

    private func show(_ banner: BannerMessage) {
        banners.append(banner)
        if banners.count > maxBanners { banners.removeFirst(banners.count - maxBanners) }
        guard let lifetime = bannerLifetime else { return }
        let id = banner.id
        Task { [weak self] in
            do { try await Task.sleep(for: lifetime) } catch { return }
            self?.dismissBanner(id)
        }
    }
}
