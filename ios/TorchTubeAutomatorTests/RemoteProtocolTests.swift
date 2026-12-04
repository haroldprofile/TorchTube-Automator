import XCTest
@testable import TorchTubeAutomator

final class RemoteProtocolTests: XCTestCase {

    func testProtocolConstantsMatchAndroidWireContract() {
        XCTAssertEqual(8765, RemoteProtocol.wifiHttpPort)
        XCTAssertEqual(8766, RemoteProtocol.wifiDiscoveryPort)
        XCTAssertEqual("TORCHTUBE_DISCOVER", RemoteProtocol.discoverPing)
        XCTAssertEqual("TORCHTUBE_HOST", RemoteProtocol.discoverPrefix)
        XCTAssertEqual("TorchTubeRemote", RemoteProtocol.btServiceName)
        XCTAssertEqual("8f4b2c10-6a9d-4e3b-9c2f-7d1e5a8b4c90", RemoteProtocol.btUuidString)
        XCTAssertEqual("8f4b2c11-6a9d-4e3b-9c2f-7d1e5a8b4c90", RemoteProtocol.bleRequestCharUuidString)
        XCTAssertEqual("8f4b2c12-6a9d-4e3b-9c2f-7d1e5a8b4c90", RemoteProtocol.bleResponseCharUuidString)
        XCTAssertEqual("torchtube://pair?", RemoteProtocol.pairingQrPrefix)

        XCTAssertEqual("PING", RemoteProtocol.cmdPing)
        XCTAssertEqual("STATUS", RemoteProtocol.cmdStatus)
        XCTAssertEqual("START", RemoteProtocol.cmdStart)
        XCTAssertEqual("STOP", RemoteProtocol.cmdStop)
        XCTAssertEqual("TORCH_ON", RemoteProtocol.cmdTorchOn)
        XCTAssertEqual("TORCH_OFF", RemoteProtocol.cmdTorchOff)
        XCTAssertEqual("VOL_UP", RemoteProtocol.cmdVolUp)
        XCTAssertEqual("VOL_DOWN", RemoteProtocol.cmdVolDown)
        XCTAssertEqual("SET_VOL", RemoteProtocol.cmdSetVol)
        XCTAssertEqual("PREV_TRACK", RemoteProtocol.cmdPrevTrack)
        XCTAssertEqual("NEXT_TRACK", RemoteProtocol.cmdNextTrack)
        XCTAssertEqual("SET_MODE", RemoteProtocol.cmdSetMode)
        XCTAssertEqual("SET_SCHEDULE", RemoteProtocol.cmdSetSchedule)
    }

    func testEncodeAndDecodeRoundTripPreservesCommandAndParams() {
        let req = RemoteRequest(
            pin: "4821",
            cmd: RemoteProtocol.cmdSetSchedule,
            params: [
                "startEnabled": "true",
                "startHour": "6",
                "startMinute": "45"
            ]
        )
        let encoded = RemoteProtocol.encode(req)
        let decoded = RemoteProtocol.decode("/cmd?\(encoded)")
        XCTAssertNotNil(decoded)
        XCTAssertEqual("4821", decoded?.pin)
        XCTAssertEqual(RemoteProtocol.cmdSetSchedule, decoded?.cmd)
        XCTAssertEqual(.setSchedule, decoded?.command)
        XCTAssertEqual("true", decoded?.params["startEnabled"])
        XCTAssertEqual("6", decoded?.params["startHour"])
        XCTAssertEqual("45", decoded?.params["startMinute"])
    }

    func testFormUrlEncodingAndPlusDecodingForSpacesAndSpecialChars() {
        let req = RemoteRequest(
            pin: "1234",
            command: .setMode,
            params: ["label": "Morning Track 1&2=Go"]
        )
        let encoded = RemoteProtocol.encode(req)
        XCTAssertTrue(encoded.contains("label=Morning+Track+1%262%3DGo"))

        let decoded = RemoteProtocol.decode("/cmd?pin=1234&cmd=set_mode&label=Morning+Track+1%262%3DGo")
        XCTAssertEqual("SET_MODE", decoded?.cmd)
        XCTAssertEqual(.setMode, decoded?.command)
        XCTAssertEqual("Morning Track 1&2=Go", decoded?.params["label"])
    }

    func testValidatePinAndIsValidPinRules() {
        XCTAssertTrue(RemoteProtocol.validatePin(expectedPin: "1234", providedPin: " 1234 "))
        XCTAssertFalse(RemoteProtocol.validatePin(expectedPin: "1234", providedPin: "9999"))
        XCTAssertFalse(RemoteProtocol.validatePin(expectedPin: "", providedPin: ""))
        XCTAssertFalse(RemoteProtocol.validatePin(expectedPin: "   ", providedPin: ""))

        XCTAssertTrue(RemoteProtocol.isValidPin("1234"))
        XCTAssertTrue(RemoteProtocol.isValidPin("12345678"))
        XCTAssertFalse(RemoteProtocol.isValidPin("123"))
        XCTAssertFalse(RemoteProtocol.isValidPin("123456789"))
        XCTAssertFalse(RemoteProtocol.isValidPin("12a4"))
        XCTAssertFalse(RemoteProtocol.isValidPin(""))
    }

    func testMalformedInputReturnsNull() {
        XCTAssertNil(RemoteProtocol.decode(""))
        XCTAssertNil(RemoteProtocol.decode("   "))
        XCTAssertNil(RemoteProtocol.decode("pin=1234"))
        XCTAssertNil(RemoteProtocol.decode("/cmd?"))
        XCTAssertNil(RemoteProtocol.decode("/cmd?pin=1234&cmd="))
    }

    func testPairingQrRoundTripCaseInsensitivityAndValidation() {
        let qr = RemoteProtocol.buildPairingQr(ip: "192.168.1.42", port: 8765, pin: "4821")
        let parsed = RemoteProtocol.parsePairingQr(qr)
        XCTAssertNotNil(parsed)
        XCTAssertEqual("192.168.1.42", parsed?.ip)
        XCTAssertEqual(8765, parsed?.port)
        XCTAssertEqual("4821", parsed?.pin)

        // Case-insensitive prefix & parameter keys, plus '+' space decoding
        let mixedCase = RemoteProtocol.parsePairingQr("  TORCHTUBE://PAIR?IP=192.168.1.99&PORT=9123&PIN=12+34  ")
        XCTAssertEqual("192.168.1.99", mixedCase?.ip)
        XCTAssertEqual(9123, mixedCase?.port)
        XCTAssertEqual("12 34", mixedCase?.pin)

        // Invalid/missing port defaults to 8765
        let defaultPort = RemoteProtocol.parsePairingQr("torchtube://pair?ip=10.0.0.5&port=99999&pin=1234")
        XCTAssertEqual(8765, defaultPort?.port)

        XCTAssertNil(RemoteProtocol.parsePairingQr("https://example.com"))
        XCTAssertNil(RemoteProtocol.parsePairingQr("torchtube://pair?"))
        XCTAssertNil(RemoteProtocol.parsePairingQr("torchtube://pair?ip=192.168.1.42"))
        XCTAssertNil(RemoteProtocol.parsePairingQr("torchtube://pair?pin=1234"))
    }

    func testParseStatusReplyAndStructuredStatusResponse() {
        let raw = "OK:STATUS:torch=ON|vol=80|mode=BOTH|playing=Morning Track.mp3"
        let statusMap = RemoteProtocol.parseStatusReply(raw)
        XCTAssertEqual("ON", statusMap["torch"])
        XCTAssertEqual("80", statusMap["vol"])
        XCTAssertEqual("BOTH", statusMap["mode"])
        XCTAssertEqual("Morning Track.mp3", statusMap["playing"])
        XCTAssertTrue(RemoteProtocol.parseStatusReply("ERR:BAD_PIN").isEmpty)

        let structured = RemoteProtocol.parseStatusResponse(raw)
        XCTAssertEqual(
            RemoteStatus(torchOn: true, volumePercent: 80, mode: "BOTH", playing: "Morning Track.mp3"),
            structured
        )
        XCTAssertEqual(.both, structured?.actionMode)

        let clamped = RemoteProtocol.parseStatusResponse("OK:STATUS:torch=OFF|vol=140|mode=PINK|playing=")
        XCTAssertEqual(false, clamped?.torchOn)
        XCTAssertEqual(100, clamped?.volumePercent)
        XCTAssertEqual("Idle", clamped?.playing)
        XCTAssertNil(clamped?.actionMode)
        XCTAssertNil(RemoteProtocol.parseStatusResponse("ERR:BAD_PIN"))
    }

    func testSetVolumeAndTrackCommandsEncodeAndDecodeCleanly() {
        let volReq = RemoteRequest(pin: "1234", cmd: RemoteProtocol.cmdSetVol, params: ["percent": "65"])
        let decodedVol = RemoteProtocol.decode(RemoteProtocol.encode(volReq))
        XCTAssertEqual(RemoteProtocol.cmdSetVol, decodedVol?.cmd)
        XCTAssertEqual(.setVol, decodedVol?.command)
        XCTAssertEqual("65", decodedVol?.params["percent"])

        let nextReq = RemoteProtocol.decode(RemoteProtocol.encode(RemoteRequest(pin: "1234", cmd: RemoteProtocol.cmdNextTrack)))
        XCTAssertEqual(RemoteProtocol.cmdNextTrack, nextReq?.cmd)
        XCTAssertEqual(.nextTrack, nextReq?.command)

        let prevReq = RemoteProtocol.decode(RemoteProtocol.encode(RemoteRequest(pin: "1234", command: .prevTrack)))
        XCTAssertEqual(RemoteProtocol.cmdPrevTrack, prevReq?.cmd)
        XCTAssertEqual(.prevTrack, prevReq?.command)
    }
}
