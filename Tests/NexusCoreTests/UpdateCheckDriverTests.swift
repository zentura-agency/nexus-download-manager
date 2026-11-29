import Testing
@testable import NexusCore

/// Behaves like Sparkle 2.10's `SPUUpdater`: `startUpdater` runs once, `checkForUpdates` before
/// the start is ignored, and the scheduled check runs only while started with automatic checks on.
@MainActor
private final class FakeSparkle: UpdaterControlling {
    var automaticallyChecksForUpdates = false
    private(set) var started = false
    private(set) var userChecks = 0
    /// The setting the first update cycle saw.
    private(set) var automaticAtStart: Bool?

    func startUpdater() {
        guard !started else { return }
        started = true
        automaticAtStart = automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        if started { userChecks += 1 }
    }

    var schedulesDailyCheck: Bool { started && automaticallyChecksForUpdates }
}

@Suite("Update checks")
@MainActor
struct UpdateCheckDriverTests {
    @Test("Check Now works when automatic checks are off")
    func checkNowWithAutomaticChecksOff() {
        let sparkle = FakeSparkle()
        let driver = UpdateCheckDriver(control: sparkle)
        driver.setAutomaticChecks(false)            // the setting at launch
        #expect(!sparkle.schedulesDailyCheck)
        #expect(sparkle.automaticAtStart == false, "the first cycle doesn't check on its own")
        driver.checkNow()
        #expect(sparkle.userChecks == 1)
    }

    @Test("Automatic checks schedule the daily check; turning them off keeps Check Now working")
    func toggling() {
        let sparkle = FakeSparkle()
        let driver = UpdateCheckDriver(control: sparkle)
        driver.setAutomaticChecks(true)
        #expect(sparkle.schedulesDailyCheck)
        #expect(sparkle.automaticAtStart == true)
        driver.setAutomaticChecks(false)
        #expect(!sparkle.schedulesDailyCheck)
        driver.checkNow()
        #expect(sparkle.userChecks == 1)
        driver.setAutomaticChecks(true)
        #expect(sparkle.schedulesDailyCheck)
    }

    @Test("Check Now before the settings are applied still checks")
    func checkNowFirst() {
        let sparkle = FakeSparkle()
        UpdateCheckDriver(control: sparkle).checkNow()
        #expect(sparkle.userChecks == 1)
    }
}
