import AppKit
import SwiftUI
import NexusCore
import NexusUI
import NexusNetworking
import NexusBrowserBridge

// Entry point.
//   NexusDownloadManager                 normal GUI launch
//   NexusDownloadManager --smoke-test    headless bootstrap check used by the release script
//                                        (combine with NEXUS_DATA_DIR to isolate data)

let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"

if CommandLine.arguments.contains("--smoke-test") {
    let code = await SmokeTest.run(appVersion: appVersion)
    exit(code)
}

@MainActor
enum AppBootstrap {
    private(set) static var container: DependencyContainer?
    private(set) static var model: AppModel?

    static func makeModel() -> AppModel {
        let paths = AppPaths.current()
        do {
            var options = DependencyContainer.Options()
            options.updater = SparkleUpdater.makeIfConfigured()
            options.quitApplication = { await MainActor.run { NSApp.terminate(nil) } }
            options.openApplication = { await MainActor.run { ApplicationLifecycleManager.showMainWindow() } }
            let container = try DependencyContainer(paths: paths, appVersion: appVersion, options: options)
            let model = AppModel(services: container.services)
            model.appVersion = appVersion
            let secrets = container.secrets
            model.savePassword = { password in
                try AuthenticationManager(store: secrets).setProxyPassword(password)
            }
            container.prompts.attach(.init(
                download: { request in
                    Task { @MainActor in
                        model.presentDownloadPrompt(url: request.url, referrer: request.referrer ?? request.pageURL,
                                                    fileName: request.fileName, headers: request.headers,
                                                    cookies: request.cookies)
                    }
                },
                media: { candidate in
                    Task { @MainActor in model.presentMediaPrompt(candidate) }
                },
                batch: { urls in
                    Task { @MainActor in model.presentBatchPrompt(urls: urls) }
                }))
            Self.container = container
            Self.model = model
            ApplicationLifecycleManager.observeSystemPower()
            return model
        } catch {
            NexusLog.app.fault("bootstrap failed: \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Nexus Download Manager could not start"
            alert.informativeText = "The local database at \(paths.databaseURL.path) could not be opened.\n\n\(error.localizedDescription)"
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            exit(1)
        }
    }
}

struct NexusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model: AppModel

    init() {
        model = AppBootstrap.makeModel()
    }

    var body: some Scene {
        NexusMainScenes(model: model)
    }
}

NexusApp.main()
