import XCTest
@testable import TorchTubeAutomator

final class RoutineControlsTests: XCTestCase {

    func testPercentToStreamVolumeMapsAndClampsCorrectly() {
        XCTAssertEqual(0, RoutineExecutor.percentToStreamVolume(0, maxVolume: 15))
        XCTAssertEqual(8, RoutineExecutor.percentToStreamVolume(50, maxVolume: 15))
        XCTAssertEqual(15, RoutineExecutor.percentToStreamVolume(100, maxVolume: 15))
        XCTAssertEqual(0, RoutineExecutor.percentToStreamVolume(-20, maxVolume: 15))
        XCTAssertEqual(15, RoutineExecutor.percentToStreamVolume(140, maxVolume: 15))
        XCTAssertEqual(0, RoutineExecutor.percentToStreamVolume(50, maxVolume: 0))
    }

    func testStreamVolumeToPercentMapsAndClampsCorrectly() {
        XCTAssertEqual(0, RoutineExecutor.streamVolumeToPercent(0, maxVolume: 15))
        XCTAssertEqual(53, RoutineExecutor.streamVolumeToPercent(8, maxVolume: 15))
        XCTAssertEqual(100, RoutineExecutor.streamVolumeToPercent(15, maxVolume: 15))
        XCTAssertEqual(0, RoutineExecutor.streamVolumeToPercent(5, maxVolume: 0))
    }

    func testRoutineActionModeFlagsMatchExpectedTargets() {
        XCTAssertTrue(RoutineActionMode.both.includesTorch)
        XCTAssertTrue(RoutineActionMode.both.includesMedia)
        XCTAssertTrue(RoutineControls.isTorchIncluded(.both))
        XCTAssertTrue(RoutineControls.isMediaIncluded(.both))

        XCTAssertFalse(RoutineActionMode.mediaOnly.includesTorch)
        XCTAssertTrue(RoutineActionMode.mediaOnly.includesMedia)
        XCTAssertFalse(RoutineControls.isTorchIncluded(.mediaOnly))
        XCTAssertTrue(RoutineControls.isMediaIncluded(.mediaOnly))

        XCTAssertTrue(RoutineActionMode.flashlightOnly.includesTorch)
        XCTAssertFalse(RoutineActionMode.flashlightOnly.includesMedia)
        XCTAssertTrue(RoutineControls.isTorchIncluded(.flashlightOnly))
        XCTAssertFalse(RoutineControls.isMediaIncluded(.flashlightOnly))
    }

    func testBrightnessClampingAndTorchLevelMapping() {
        XCTAssertEqual(1, RoutineControls.clampBrightness(0))
        XCTAssertEqual(1, RoutineControls.clampBrightness(1))
        XCTAssertEqual(3, RoutineControls.clampBrightness(3))
        XCTAssertEqual(5, RoutineControls.clampBrightness(5))
        XCTAssertEqual(5, RoutineControls.clampBrightness(99))

        XCTAssertEqual(0.2, RoutineControls.brightnessToTorchLevel(1), accuracy: 0.001)
        XCTAssertEqual(0.4, RoutineControls.brightnessToTorchLevel(2), accuracy: 0.001)
        XCTAssertEqual(0.6, RoutineControls.brightnessToTorchLevel(3), accuracy: 0.001)
        XCTAssertEqual(0.8, RoutineControls.brightnessToTorchLevel(4), accuracy: 0.001)
        XCTAssertEqual(1.0, RoutineControls.brightnessToTorchLevel(5), accuracy: 0.001)
    }

    @MainActor
    func testRoutineExecutorVolumeBrightnessAndLifecycleState() {
        let suiteName = "com.torchtube.automator.routine.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = Prefs(userDefaults: defaults)
        prefs.targetVolumePercent = 70
        prefs.routineActionMode = .flashlightOnly

        let executor = RoutineExecutor(prefs: prefs)
        var toastMessages: [String] = []
        executor.onToastMessage = { toastMessages.append($0) }

        XCTAssertEqual(90, executor.adjustVolume(raise: true))
        XCTAssertEqual(90, prefs.targetVolumePercent)
        XCTAssertEqual(100, executor.adjustVolume(raise: true))
        XCTAssertEqual(80, executor.adjustVolume(raise: false))
        executor.applyVolumePercent(-15)
        XCTAssertEqual(0, prefs.targetVolumePercent)

        XCTAssertTrue(executor.setBrightness(2))
        XCTAssertEqual(2, executor.torchBrightness)
        _ = executor.adjustTorchBrightness(brighter: true)
        XCTAssertEqual(3, executor.torchBrightness)
        XCTAssertEqual("Flashlight brightness: 3 / 5", toastMessages.last)

        executor.startRoutine()
        XCTAssertTrue(executor.isRunning)
        executor.toggleRoutine()
        XCTAssertFalse(executor.isRunning)
    }
}
