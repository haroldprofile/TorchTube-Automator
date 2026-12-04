import XCTest
@testable import TorchTubeAutomator

final class RemoteServerHandlerTests: XCTestCase {

    func testRejectsInvalidRequestBadPinAndUnknownCommand() {
        let handler = ClosureRemoteHostHandler()

        XCTAssertEqual(
            "ERR:INVALID_REQUEST",
            RemoteServer.handleRequest("", expectedPin: "1234", deviceModel: "iPhone16,1", handler: handler)
        )
        XCTAssertEqual(
            "ERR:INVALID_REQUEST",
            RemoteServer.handleRequest("pin=1234", expectedPin: "1234", deviceModel: "iPhone16,1", handler: handler)
        )
        XCTAssertEqual(
            "ERR:BAD_PIN",
            RemoteServer.handleRequest("/cmd?pin=9999&cmd=PING", expectedPin: "1234", deviceModel: "iPhone16,1", handler: handler)
        )
        XCTAssertEqual(
            "ERR:BAD_PIN",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=PING", expectedPin: "", deviceModel: "iPhone16,1", handler: handler)
        )
        XCTAssertEqual(
            "ERR:UNKNOWN_CMD",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=DO_MAGIC", expectedPin: "1234", deviceModel: "iPhone16,1", handler: handler)
        )
    }

    func testPingAndStatusCommandsAndPlayingSanitization() {
        let handler = ClosureRemoteHostHandler(
            statusProvider: {
                RemoteHostStatus(
                    isTorchOn: true,
                    volumePercent: 85,
                    routineActionMode: .mediaOnly,
                    nowPlayingTitle: "Track|One\nLive\rMix"
                )
            }
        )

        XCTAssertEqual(
            "OK:PONG:iPhone16,1",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=PING", expectedPin: "1234", deviceModel: "iPhone16,1", handler: handler)
        )

        let statusReply = RemoteServer.handleRequest(
            "/cmd?pin=1234&cmd=STATUS",
            expectedPin: "1234",
            deviceModel: "iPhone16,1",
            handler: handler
        )
        XCTAssertEqual("OK:STATUS:torch=ON|vol=85|mode=MEDIA_ONLY|playing=Track One Live Mix", statusReply)

        let parsed = RemoteProtocol.parseStatusResponse(statusReply)
        XCTAssertEqual(true, parsed?.torchOn)
        XCTAssertEqual(85, parsed?.volumePercent)
        XCTAssertEqual(.mediaOnly, parsed?.actionMode)
        XCTAssertEqual("Track One Live Mix", parsed?.playing)

        // Blank title -> Idle, out-of-range volume clamped, nil handler falls back to defaults
        let blankHandler = ClosureRemoteHostHandler(
            statusProvider: {
                RemoteHostStatus(isTorchOn: false, volumePercent: 130, routineActionMode: .both, nowPlayingTitle: "   ")
            }
        )
        XCTAssertEqual(
            "OK:STATUS:torch=OFF|vol=100|mode=BOTH|playing=Idle",
            RemoteServer.handleRequest("pin=1234&cmd=STATUS", expectedPin: "1234", deviceModel: "iPhone", handler: blankHandler)
        )
        XCTAssertEqual(
            "OK:STATUS:torch=OFF|vol=70|mode=BOTH|playing=Idle",
            RemoteServer.handleRequest("pin=1234&cmd=STATUS", expectedPin: "1234", deviceModel: "iPhone", handler: nil)
        )
    }

    func testStartStopAndTorchCommands() {
        var started = false
        var stopped = false
        var torchCalls: [Bool] = []
        var torchSucceeds = true

        let handler = ClosureRemoteHostHandler(
            onStartRoutine: { started = true },
            onStopRoutine: { stopped = true },
            onSetTorch: { enabled in
                torchCalls.append(enabled)
                return torchSucceeds
            }
        )

        XCTAssertEqual(
            "OK:STARTED",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=START", expectedPin: "1234", handler: handler)
        )
        XCTAssertTrue(started)

        XCTAssertEqual(
            "OK:STOPPED",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=STOP", expectedPin: "1234", handler: handler)
        )
        XCTAssertTrue(stopped)

        XCTAssertEqual(
            "OK:TORCH_ON",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=TORCH_ON", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:TORCH_OFF",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=TORCH_OFF", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual([true, false], torchCalls)

        torchSucceeds = false
        XCTAssertEqual(
            "ERR:TORCH_FAILED",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=TORCH_ON", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "ERR:TORCH_FAILED",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=TORCH_OFF", expectedPin: "1234", handler: nil)
        )
    }

    func testVolumeCommandsAndBoundsClamping() {
        var adjustDirection: Bool?
        var setVolumeInput: Int?

        let handler = ClosureRemoteHostHandler(
            onAdjustVolume: { raise in
                adjustDirection = raise
                return raise ? 75 : 65
            },
            onSetVolumePercent: { pct in
                setVolumeInput = pct
                return pct
            }
        )

        XCTAssertEqual(
            "OK:VOL:75%",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=VOL_UP", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(true, adjustDirection)

        XCTAssertEqual(
            "OK:VOL:65%",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=VOL_DOWN", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(false, adjustDirection)

        XCTAssertEqual(
            "OK:VOL:42%",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_VOL&percent=42", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(42, setVolumeInput)

        XCTAssertEqual(
            "OK:VOL:100%",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_VOL&percent=150", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:VOL:0%",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_VOL&percent=-10", expectedPin: "1234", handler: handler)
        )

        XCTAssertEqual(
            "ERR:INVALID_VOLUME",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_VOL", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "ERR:INVALID_VOLUME",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_VOL&percent=loud", expectedPin: "1234", handler: handler)
        )
    }

    func testTrackNavigationCommands() {
        var prevTitle: String? = "Song A"
        var nextTitle: String? = "Song B"

        let handler = ClosureRemoteHostHandler(
            onPreviousTrack: { prevTitle },
            onNextTrack: { nextTitle }
        )

        XCTAssertEqual(
            "OK:TRACK:Song A",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=PREV_TRACK", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:TRACK:Song B",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=NEXT_TRACK", expectedPin: "1234", handler: handler)
        )

        prevTitle = "   "
        nextTitle = ""
        XCTAssertEqual(
            "OK:TRACK:Previous",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=PREV_TRACK", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:TRACK:Next",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=NEXT_TRACK", expectedPin: "1234", handler: handler)
        )

        prevTitle = nil
        nextTitle = nil
        XCTAssertEqual(
            "ERR:NO_PLAYLIST",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=PREV_TRACK", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "ERR:NO_PLAYLIST",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=NEXT_TRACK", expectedPin: "1234", handler: handler)
        )
    }

    func testSetModeCommand() {
        var receivedModes: [RoutineActionMode] = []
        let handler = ClosureRemoteHostHandler(
            onSetMode: { receivedModes.append($0) }
        )

        XCTAssertEqual(
            "OK:MODE:BOTH",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_MODE&mode=both", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:MODE:MEDIA_ONLY",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_MODE&mode=MEDIA_ONLY", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "OK:MODE:FLASHLIGHT_ONLY",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_MODE&mode=flashlight_only", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual([.both, .mediaOnly, .flashlightOnly], receivedModes)

        XCTAssertEqual(
            "ERR:INVALID_MODE",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_MODE&mode=UNKNOWN", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            "ERR:INVALID_MODE",
            RemoteServer.handleRequest("/cmd?pin=1234&cmd=SET_MODE", expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(3, receivedModes.count)
    }

    func testSetScheduleCommandStrictBoolAndPartialFields() {
        var updates: [RemoteScheduleUpdate] = []
        let handler = ClosureRemoteHostHandler(
            onUpdateSchedule: { updates.append($0) }
        )

        let fullQuery = "/cmd?pin=1234&cmd=SET_SCHEDULE&startEnabled=true&startHour=6&startMinute=30&stopEnabled=false&stopHour=7&stopMinute=15"
        XCTAssertEqual(
            "OK:SCHEDULED",
            RemoteServer.handleRequest(fullQuery, expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            RemoteScheduleUpdate(
                startEnabled: true,
                startHour: 6,
                startMinute: 30,
                stopEnabled: false,
                stopHour: 7,
                stopMinute: 15
            ),
            updates.last
        )

        // Non-strict booleans and non-numeric hours/minutes must remain nil
        let partialQuery = "/cmd?pin=1234&cmd=SET_SCHEDULE&startEnabled=TRUE&startHour=8&stopHour=bad"
        XCTAssertEqual(
            "OK:SCHEDULED",
            RemoteServer.handleRequest(partialQuery, expectedPin: "1234", handler: handler)
        )
        XCTAssertEqual(
            RemoteScheduleUpdate(
                startEnabled: nil,
                startHour: 8,
                startMinute: nil,
                stopEnabled: nil,
                stopHour: nil,
                stopMinute: nil
            ),
            updates.last
        )
    }

    func testGetLocalWifiIpAndDefaultDeviceModel() {
        let ip = RemoteServer.getLocalWifiIp()
        XCTAssertFalse(ip.isEmpty)
        if ip != "Unavailable" {
            XCTAssertNotEqual("127.0.0.1", ip)
            XCTAssertFalse(ip.hasPrefix("169.254."))
            XCTAssertEqual(4, ip.split(separator: ".").count)
        }
        XCTAssertFalse(RemoteServer.defaultDeviceModel().isEmpty)
    }

    func testDiscoverWifiHostsTaskCancellationReturnsPromptly() {
        let preExp = expectation(description: "pre-cancelled discoverWifiHosts returns promptly")
        let preCancelled = Task {
            let devices = await RemoteClient.discoverWifiHosts(timeout: 5.0)
            _ = devices
            preExp.fulfill()
        }
        preCancelled.cancel()
        wait(for: [preExp], timeout: 2.0)

        let inFlightExp = expectation(description: "in-flight cancelled discoverWifiHosts returns promptly")
        let inFlightTask = Task {
            let devices = await RemoteClient.discoverWifiHosts(timeout: 5.0)
            _ = devices
            inFlightExp.fulfill()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            inFlightTask.cancel()
        }
        wait(for: [inFlightExp], timeout: 2.0)
    }

    func testRemoteServerDeinitWhileInactiveDoesNotCrash() {
        let handler = ClosureRemoteHostHandler()
        weak var weakServer: RemoteServer?
        do {
            let server = RemoteServer(
                expectedPinProvider: { "1234" },
                deviceModel: "iPhoneTest",
                delegate: handler,
                dispatchDelegateOnMain: false
            )
            weakServer = server
            XCTAssertFalse(server.isRunning)
        }
        XCTAssertNil(weakServer)
    }
}
