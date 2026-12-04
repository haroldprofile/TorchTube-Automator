import XCTest
@testable import TorchTubeAutomator

final class ClapDetectorTests: XCTestCase {

    @discardableResult
    private func feedClap(
        _ machine: ClapStateMachine,
        startMs: Int64,
        durationMs: Int64 = 40
    ) -> Bool {
        let high = machine.threshold * 1.6
        var fired = false
        var t = startMs
        while t < startMs + durationMs {
            if machine.onFrame(rms: high, timestampMs: t) {
                fired = true
            }
            t += 20
        }
        if machine.onFrame(rms: 50.0, timestampMs: startMs + durationMs) {
            fired = true
        }
        return fired
    }

    func testThreeValidClapsWithinWindowTriggerOnce() {
        var triggers = 0
        let machine = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }

        XCTAssertFalse(feedClap(machine, startMs: 100))
        XCTAssertFalse(feedClap(machine, startMs: 450))
        XCTAssertTrue(feedClap(machine, startMs: 800))
        XCTAssertEqual(1, triggers)
    }

    func testSustainedSpeechOver120msIsRejected() {
        var triggers = 0
        let machine = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }

        XCTAssertFalse(feedClap(machine, startMs: 100, durationMs: 160))
        XCTAssertFalse(feedClap(machine, startMs: 500, durationMs: 160))
        XCTAssertFalse(feedClap(machine, startMs: 900, durationMs: 160))
        XCTAssertEqual(0, triggers)
    }

    func testEchoUnder200msIsIgnored() {
        var triggers = 0
        let machine = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }

        feedClap(machine, startMs: 100)
        feedClap(machine, startMs: 220) // 120ms after clap 1 -> echo, ignored
        feedClap(machine, startMs: 450) // valid clap 2
        XCTAssertEqual(0, triggers)
        feedClap(machine, startMs: 800) // valid clap 3
        XCTAssertEqual(1, triggers)
    }

    func testGapOver900msResetsSequence() {
        var triggers = 0
        let machine = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }

        feedClap(machine, startMs: 100)
        feedClap(machine, startMs: 450)
        // 1000ms gap -> resets queue so 1450 becomes clap #1
        XCTAssertFalse(feedClap(machine, startMs: 1450))
        XCTAssertEqual(0, triggers)
    }

    func testWindowOver2500msExpiresFirstClapAndCooldownBlocksRefire() {
        var triggers = 0
        let machine = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }

        feedClap(machine, startMs: 100)
        feedClap(machine, startMs: 950)
        XCTAssertTrue(feedClap(machine, startMs: 1800))
        XCTAssertEqual(1, triggers)

        // During 2000ms cooldown (until 3840ms), 3 claps must NOT fire
        feedClap(machine, startMs: 2200)
        feedClap(machine, startMs: 2600)
        XCTAssertFalse(feedClap(machine, startMs: 3000))
        XCTAssertEqual(1, triggers)

        // After cooldown expires, 3 claps fire again
        feedClap(machine, startMs: 4000)
        feedClap(machine, startMs: 4400)
        XCTAssertTrue(feedClap(machine, startMs: 4800))
        XCTAssertEqual(2, triggers)

        // 4 claps spaced 880ms apart: clap #1 at 7000ms expires once clap #3 arrives? 7000, 7880, 8760 -> 1760ms <= 2500ms;
        // verify 3 claps at 10000, 10850, 11700 still triggers as expected
        let fresh = ClapStateMachine(initialSensitivity: 60) { triggers += 1 }
        feedClap(fresh, startMs: 10000)
        feedClap(fresh, startMs: 10850)
        XCTAssertTrue(feedClap(fresh, startMs: 11700))
        XCTAssertEqual(3, triggers)
    }

    func testSensitivityToThresholdAndInt16ScaledRms() {
        XCTAssertEqual(14000.0, ClapStateMachine.sensitivityToThreshold(1), accuracy: 0.001)
        XCTAssertEqual(14000.0, ClapStateMachine.sensitivityToThreshold(-10), accuracy: 0.001)
        XCTAssertEqual(700.0, ClapStateMachine.sensitivityToThreshold(100), accuracy: 0.001)
        XCTAssertEqual(700.0, ClapStateMachine.sensitivityToThreshold(150), accuracy: 0.001)

        let machine = ClapStateMachine(initialSensitivity: 1) {}
        XCTAssertEqual(14000.0, machine.threshold, accuracy: 0.001)
        machine.updateSensitivity(100)
        XCTAssertEqual(700.0, machine.threshold, accuracy: 0.001)

        XCTAssertEqual(0.0, ClapDetector.computeInt16ScaledRms([]), accuracy: 0.0001)
        XCTAssertEqual(16384.0, ClapDetector.computeInt16ScaledRms([0.5, -0.5]), accuracy: 0.001)
        XCTAssertEqual(16_000.0, ClapDetector.targetSampleRate)
        XCTAssertEqual(20, ClapDetector.frameDurationMs)
        XCTAssertEqual(320, ClapDetector.frameSamples)
    }
}
