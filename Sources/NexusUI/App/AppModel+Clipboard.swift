import AppKit
import NexusCore

/// Clipboard monitoring (`settings.general.monitorClipboard`): when a new download link is copied,
/// a banner offers to add it. The pasteboard change count is polled once per second, which is the
/// only mechanism macOS offers and costs a single integer read while idle.
extension AppModel {
    func startClipboardMonitor(interval: Duration = .seconds(1)) {
        var lastChange = NSPasteboard.general.changeCount
        var lastOffered: String?
        let task = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self else { return }
                let change = NSPasteboard.general.changeCount
                guard change != lastChange else { continue }
                lastChange = change
                guard self.settings.general.monitorClipboard,
                      let text = SystemActions.pasteboardString()?.trimmingCharacters(in: .whitespacesAndNewlines),
                      text != lastOffered,
                      let url = ClipboardLinkDetector.downloadURL(in: text) else { continue }
                lastOffered = text
                self.coordinator.offer(title: "Link copied", message: URLValidator.redacted(url),
                                       action: .addDownload(url))
            }
        }
        addSubscription(task)
    }
}

/// Decides whether copied text is a link worth offering (pure, unit tested).
enum ClipboardLinkDetector {
    static func downloadURL(in text: String) -> URL? {
        guard !text.isEmpty, !text.contains("\n"), text.count <= 4096 else { return nil }
        let lower = text.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("ftp://") else { return nil }
        return try? URLValidator.validateDownloadURL(text)
    }
}
