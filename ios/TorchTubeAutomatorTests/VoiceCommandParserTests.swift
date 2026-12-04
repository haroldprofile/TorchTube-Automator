import XCTest
@testable import TorchTubeAutomator

final class VoiceCommandParserTests: XCTestCase {

    func testParsesStartAndStopCommands() {
        XCTAssertEqual(
            .start,
            VoiceCommandParser.parse(["please lights and video now"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .stop,
            VoiceCommandParser.parse(["STOP ROUTINE"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .stop,
            VoiceCommandParser.parse(["turn off"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .start,
            VoiceCommandParser.parse("Lights And Video", startPhrase: "lights and video")
        )
    }

    func testParsesVolumeUpAndDownCommands() {
        XCTAssertEqual(
            .volumeUp,
            VoiceCommandParser.parse(["Volume Up"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeUp,
            VoiceCommandParser.parse(["make it louder"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeUp,
            VoiceCommandParser.parse(["increase volume"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeDown,
            VoiceCommandParser.parse(["volume down please"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeDown,
            VoiceCommandParser.parse(["lower volume"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeDown,
            VoiceCommandParser.parse(["quieter"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .volumeDown,
            VoiceCommandParser.parse(["decrease volume"], startPhrase: "lights and video")
        )
    }

    func testParsesFlashlightBrightnessCommands() {
        XCTAssertEqual(
            .torchBrighter,
            VoiceCommandParser.parse(["flashlight brighter"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchBrighter,
            VoiceCommandParser.parse(["torch brighter"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchBrighter,
            VoiceCommandParser.parse(["brighter light"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchBrighter,
            VoiceCommandParser.parse(["increase brightness"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchDimmer,
            VoiceCommandParser.parse(["flashlight dimmer"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchDimmer,
            VoiceCommandParser.parse(["torch dimmer"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchDimmer,
            VoiceCommandParser.parse(["dimmer light"], startPhrase: "lights and video")
        )
        XCTAssertEqual(
            .torchDimmer,
            VoiceCommandParser.parse(["decrease brightness"], startPhrase: "lights and video")
        )
    }

    func testPriorityOrderAndBlankStartPhrase() {
        // Stop takes precedence over custom start phrase
        XCTAssertEqual(
            .stop,
            VoiceCommandParser.parse(["stop routine"], startPhrase: "stop routine")
        )
        // Blank start phrase should never trigger .start
        XCTAssertNil(VoiceCommandParser.parse(["anything"], startPhrase: "   "))
    }

    func testIgnoresUnrecognizedSpeech() {
        XCTAssertNil(VoiceCommandParser.parse(["hello world", "weather today"], startPhrase: "lights and video"))
        XCTAssertNil(VoiceCommandParser.parse([], startPhrase: "lights and video"))
        XCTAssertNil(VoiceCommandParser.parse(["   "], startPhrase: "lights and video"))
    }

    func testDebouncerEnforcesRoutineAndAdjustmentIntervalsAndReset() {
        XCTAssertEqual(2000, VoiceCommandParser.routineDebounceMs)
        XCTAssertEqual(1200, VoiceCommandParser.adjustDebounceMs)
        XCTAssertEqual(2000, VoiceCommandParser.debounceIntervalMs(for: .start))
        XCTAssertEqual(2000, VoiceCommandParser.debounceIntervalMs(for: .stop))
        XCTAssertEqual(1200, VoiceCommandParser.debounceIntervalMs(for: .volumeUp))
        XCTAssertEqual(1200, VoiceCommandParser.debounceIntervalMs(for: .torchDimmer))

        let debouncer = VoiceCommandDebouncer()
        XCTAssertTrue(debouncer.shouldAccept(.start, nowMs: 1000))
        XCTAssertFalse(debouncer.shouldAccept(.stop, nowMs: 2500))
        XCTAssertTrue(debouncer.shouldAccept(.stop, nowMs: 3000))

        XCTAssertFalse(debouncer.shouldAccept(.volumeUp, nowMs: 4100))
        XCTAssertTrue(debouncer.shouldAccept(.volumeUp, nowMs: 4200))

        debouncer.reset()
        XCTAssertTrue(debouncer.shouldAccept(.start, nowMs: 4250))
    }
}
