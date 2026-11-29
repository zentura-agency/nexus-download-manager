import Foundation
import NexusCore

/// What an opened/dropped URL or text should do (pure classification, unit tested).
enum IncomingContent: Equatable, Sendable {
    case magnet(String)
    case torrentFiles([URL])
    case download(url: URL, referrer: URL?, fileName: String?)
    case batch(String)
    case unsupported(String)
}

enum IncomingContentParser {
    /// Classifies URLs from `application(_:open:)`, Finder, the URL scheme or drag and drop.
    static func classify(urls: [URL]) -> [IncomingContent] {
        var result: [IncomingContent] = []
        var torrentFiles: [URL] = []
        var downloads: [URL] = []
        for url in urls {
            switch url.scheme?.lowercased() {
            case "magnet":
                result.append(.magnet(url.absoluteString))
            case "file":
                if url.pathExtension.lowercased() == "torrent" {
                    torrentFiles.append(url)
                } else {
                    result.append(.unsupported("Only .torrent files can be opened (\(url.lastPathComponent))."))
                }
            case "http", "https", "ftp":
                downloads.append(url)
            case AppPaths.urlScheme:
                result.append(classifyAppScheme(url))
            default:
                result.append(.unsupported("Unsupported link type “\(url.scheme ?? "unknown")”."))
            }
        }
        if !torrentFiles.isEmpty { result.insert(.torrentFiles(torrentFiles), at: 0) }
        if downloads.count == 1, let only = downloads.first {
            result.append(.download(url: only, referrer: nil, fileName: nil))
        } else if downloads.count > 1 {
            result.append(.batch(downloads.map(\.absoluteString).joined(separator: "\n")))
        }
        return result
    }

    /// `nexusdm://add?url=<encoded>&referrer=<encoded>&filename=<name>` or `nexusdm://magnet?uri=…`.
    static func classifyAppScheme(_ url: URL) -> IncomingContent {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = comps?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let uri = value("uri") ?? value("magnet"), uri.lowercased().hasPrefix("magnet:") {
            return .magnet(uri)
        }
        guard let raw = value("url"), let target = try? URLValidator.validateDownloadURL(raw) else {
            return .unsupported("The link doesn't contain a valid download URL.")
        }
        let referrer = value("referrer").flatMap { URL(string: $0) }
        return .download(url: target, referrer: referrer, fileName: value("filename").map { FilenameSanitizer.sanitize($0) })
    }

    /// Classifies dropped or pasted text.
    static func classify(text: String) -> IncomingContent? {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        if first.lowercased().hasPrefix("magnet:") { return .magnet(first) }
        if lines.count > 1 { return .batch(lines.joined(separator: "\n")) }
        if let url = try? URLValidator.validateDownloadURL(first) {
            return .download(url: url, referrer: nil, fileName: nil)
        }
        return .unsupported("The dropped text isn't a download link or magnet link.")
    }
}

extension AppModel {
    /// Routes URLs opened by the system (Finder, the `nexusdm` URL scheme, `magnet:` links, dropped
    /// files): magnet links open the Add Torrent sheet, `.torrent` files open the Add Torrent sheet with
    /// file selection, http/https/ftp URLs open a prefilled Add Download sheet (several URLs open
    /// the Batch Add sheet).
    public func handleOpen(urls: [URL]) {
        for content in IncomingContentParser.classify(urls: urls) { route(content) }
    }

    /// Opens the Add Download sheet prefilled with `url` (used by the browser bridge and URL scheme).
    /// Pages on named video sites (YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn) open the
    /// quality picker instead, which reads the page through the site engine.
    public func presentAddDownload(url: URL, referrer: URL?, fileName: String?) {
        if let match = SitePageClassifier.classify(url) {
            openSitePage(match.canonicalURL)
            return
        }
        // A playlist or channel address: the chooser lists its videos.
        if let list = SitePageClassifier.playlist(url) {
            openSitePage(list.canonicalURL)
            return
        }
        coordinator.present(.addDownload(AddDownloadPrefill(url: url.absoluteString, referrer: referrer, fileName: fileName)))
    }

    /// Shows the quality picker for a supported video site page. `cookieHeader`/`userAgent` are the
    /// user's own browser session for that site (used only if they allow it); `asPrompt` shows it as
    /// a floating pop-up (browser) instead of a sheet on the main window. `options` carries the
    /// New Download form's choices (folder, queue, priority, speed limit, Start now).
    public func openSitePage(_ url: URL, title: String? = nil, cookieHeader: String? = nil, userAgent: String? = nil,
                             asPrompt: Bool = false, options: SiteDownloadOptions? = nil) {
        let candidate = MediaCandidate(url: url, kind: .sitePage, pageURL: url, pageTitle: title,
                                       cookieHeader: cookieHeader, userAgent: userAgent, siteOptions: options)
        if asPrompt {
            presentMediaPrompt(candidate)
        } else {
            coordinator.present(.media(candidate))
        }
    }

    /// Handles text dropped onto the window or pasted.
    func handleDroppedText(_ text: String) {
        guard let content = IncomingContentParser.classify(text: text) else { return }
        route(content)
    }

    func route(_ content: IncomingContent) {
        switch content {
        case .magnet(let uri):
            coordinator.present(.addTorrent(AddTorrentPrefill(magnet: uri, files: [])))
        case .torrentFiles(let files):
            coordinator.present(.addTorrent(AddTorrentPrefill(magnet: nil, files: files)))
        case .download(let url, let referrer, let fileName):
            presentAddDownload(url: url, referrer: referrer, fileName: fileName)
        case .batch(let text):
            coordinator.present(.batchAdd(text))
        case .unsupported(let message):
            coordinator.report(NexusError.unsupported(message), context: "Open")
        }
    }
}
