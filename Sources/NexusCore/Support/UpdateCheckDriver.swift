import Foundation

/// The parts of Sparkle's updater that Nexus drives. A protocol so the rules in
/// `UpdateCheckDriver` can be tested without Sparkle.
@MainActor
public protocol UpdaterControlling: AnyObject {
    /// The daily scheduled check.
    var automaticallyChecksForUpdates: Bool { get set }
    /// Starts the updater. Calling it again does nothing.
    func startUpdater()
    /// A check the user asked for. Sparkle ignores it until the updater has started.
    func checkForUpdates()
}

/// How Nexus drives Sparkle.
///
/// The updater is always started, whatever the setting. Sparkle ignores `checkForUpdates()` until
/// `startUpdater()` has run, so starting it only while automatic checks were on made **Check Now**
/// do nothing with them off. The setting only turns the scheduled check on or off. It is applied
/// before the start, so the first update cycle already follows it.
@MainActor
public final class UpdateCheckDriver {
    private let control: any UpdaterControlling

    public init(control: any UpdaterControlling) {
        self.control = control
    }

    public func setAutomaticChecks(_ enabled: Bool) {
        control.automaticallyChecksForUpdates = enabled
        control.startUpdater()
    }

    public func checkNow() {
        control.startUpdater()
        control.checkForUpdates()
    }
}
