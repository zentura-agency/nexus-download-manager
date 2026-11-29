import Foundation
import NexusCore
import Sparkle

/// Optional automatic updates through Sparkle 2.
///
/// Only created when the bundle's Info.plist contains both `SUFeedURL` and `SUPublicEDKey`
/// (set at build time by `scripts/build-app.sh` from `NEXUS_SPARKLE_FEED_URL` /
/// `NEXUS_SPARKLE_PUBLIC_KEY`, see scripts/release.config). Automatic checks follow *Check for
/// updates automatically* in Settings → Privacy (on by default): Sparkle reads the appcast of the
/// newest GitHub release about once a day, shows the release notes and installs the update after
/// verifying its Ed25519 signature. `UpdateCheckDriver` keeps **Check Now** working with them off.
@MainActor
final class SparkleUpdater: UpdateChecking, @unchecked Sendable {
    // @unchecked: the controller is only touched on the main actor (all methods hop there).
    private let controller: SPUStandardUpdaterController
    private let driver: UpdateCheckDriver
    nonisolated let isAvailable = true

    init() {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        driver = UpdateCheckDriver(control: SparkleControl(controller: controller))
    }

    static func makeIfConfigured(bundle: Bundle = .main) -> SparkleUpdater? {
        guard let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty,
              !feed.contains("__"), URL(string: feed)?.scheme == "https",
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty, !key.contains("__")
        else { return nil }
        return SparkleUpdater()
    }

    nonisolated func checkForUpdates() async {
        await MainActor.run { driver.checkNow() }
    }

    nonisolated func setAutomaticChecks(_ enabled: Bool) async {
        await MainActor.run { driver.setAutomaticChecks(enabled) }
    }
}

/// Sparkle's controller seen through `UpdaterControlling`.
@MainActor
private final class SparkleControl: UpdaterControlling {
    private let controller: SPUStandardUpdaterController

    init(controller: SPUStandardUpdaterController) {
        self.controller = controller
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func startUpdater() { controller.startUpdater() }
    func checkForUpdates() { controller.updater.checkForUpdates() }
}
