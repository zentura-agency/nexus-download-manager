import Foundation
import NexusCore

extension BrowserIntegrationManager {
    /// Handles one raw JSON request (as received over IPC) and returns the JSON response.
    /// Never throws: malformed or invalid requests produce a `rejected`/`invalid` response.
    public func handle(message data: Data) async -> Data {
        do {
            let message = try BrowserMessageValidator.decode(data)
            let response = await handle(message)
            return BrowserResponseMessage(requestId: message.requestId, response: response).encodedOrFallback()
        } catch let rejection as BrowserMessageRejection {
            NexusLog.browser.notice("Rejected browser message: \(rejection.reason, privacy: .public)")
            return BrowserResponseMessage(requestId: rejection.requestId,
                                          response: .rejected(reason: .invalid, message: rejection.reason)).encodedOrFallback()
        } catch {
            return BrowserResponseMessage(requestId: nil, response: .error(message: "internal error")).encodedOrFallback()
        }
    }

    /// Handles one validated request.
    public func handle(_ message: BrowserRequestMessage) async -> BrowserResponse {
        await noteSeen(message.browser, extensionVersion: message.extensionVersion)
        let settings = await browserSettings()
        let enabled = await isEnabled(message.browser)
        switch message.request {
        case .ping:
            return .pong(appVersion: appVersion)
        case .getConfig:
            return .config(BrowserConfigPayload(settings: settings, browserEnabled: enabled))
        case .download(let request):
            return await processDownload(request, settings: settings, browserEnabled: enabled)
        case .downloadBatch(let batch):
            guard enabled else {
                return .rejected(reason: .disabled, message: "\(message.browser.displayName) integration is disabled")
            }
            let requests = batch.downloadRequests(browser: message.browser, extensionVersion: message.extensionVersion)
            NexusLog.browser.info("Browser batch of \(requests.count) URL(s) from \(message.browser.rawValue, privacy: .public)")
            switch await handlerSet.onBatch(requests) {
            case .success(let ids): return .accepted(downloadIDs: ids)
            case .failure(let error): return .rejected(reason: .error, message: error.localizedDescription)
            }
        case .media(let report):
            guard enabled, settings.detectMedia else { return .rejected(reason: .disabled, message: "media detection is off") }
            recordMedia(report.candidates)
            return .accepted(downloadIDs: [])
        case .openApp:
            await handlerSet.onOpenApp()
            return .accepted(downloadIDs: [])
        }
    }

    /// Entry point for `nexusdm://` URLs (Safari Web Extension handler, other apps, links).
    /// Returns the created download ids (empty for `nexusdm://open`).
    public func handle(urlSchemeRequest url: URL) async -> Result<[UUID], NexusError> {
        let action: NexusURLSchemeAction
        do {
            action = try NexusURLSchemeCodec.decode(url)
        } catch {
            NexusLog.browser.notice("Rejected nexusdm URL: \(error.localizedDescription, privacy: .public)")
            return .failure(NexusError.wrap(error))
        }
        let settings = await browserSettings()
        switch action {
        case .open:
            await handlerSet.onOpenApp()
            return .success([])
        case .add(let request):
            await noteSeen(request.browser, extensionVersion: nil)
            let enabled = await isEnabled(request.browser)
            switch CapturePolicy.evaluate(request, settings: settings, browserEnabled: enabled) {
            case .reject(_, let reason):
                return .failure(.unsupported(reason))
            case .accept(let accepted):
                return await handlerSet.onDownload(accepted).map { [$0] }
            }
        case .addBatch(let requests):
            guard let browser = requests.first?.browser else { return .failure(.invalidArgument("no URLs")) }
            guard await isEnabled(browser) else { return .failure(.unsupported("\(browser.displayName) integration is disabled")) }
            return await handlerSet.onBatch(requests)
        }
    }

    func processDownload(_ request: BrowserDownloadRequest, settings: BrowserSettings,
                         browserEnabled: Bool) async -> BrowserResponse {
        switch CapturePolicy.evaluate(request, settings: settings, browserEnabled: browserEnabled) {
        case .reject(let reason, let message):
            NexusLog.browser.info("Browser download not captured (\(reason.rawValue, privacy: .public)): \(URLValidator.redacted(request.url), privacy: .private)")
            return .rejected(reason: reason, message: message)
        case .accept(let accepted):
            NexusLog.browser.info("Browser download from \(request.browser.rawValue, privacy: .public) (explicit: \(request.explicit, privacy: .public)): \(URLValidator.redacted(request.url), privacy: .private)")
            switch await handlerSet.onDownload(accepted) {
            case .success(let id): return .accepted(downloadIDs: [id])
            case .failure(let error): return .rejected(reason: .error, message: error.localizedDescription)
            }
        }
    }
}
