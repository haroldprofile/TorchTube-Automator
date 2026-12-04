import Foundation

public enum RemoteCommand: String, CaseIterable, Codable, Sendable {
    case ping = "PING"
    case status = "STATUS"
    case start = "START"
    case stop = "STOP"
    case torchOn = "TORCH_ON"
    case torchOff = "TORCH_OFF"
    case volUp = "VOL_UP"
    case volDown = "VOL_DOWN"
    case setVol = "SET_VOL"
    case prevTrack = "PREV_TRACK"
    case nextTrack = "NEXT_TRACK"
    case setMode = "SET_MODE"
    case setSchedule = "SET_SCHEDULE"
}

public struct RemoteRequest: Equatable, Hashable, Codable, Sendable {
    public let pin: String
    public let cmd: String
    public let params: [String: String]

    public init(pin: String, cmd: String, params: [String: String] = [:]) {
        self.pin = pin
        self.cmd = cmd
        self.params = params
    }

    public init(pin: String, command: RemoteCommand, params: [String: String] = [:]) {
        self.pin = pin
        self.cmd = command.rawValue
        self.params = params
    }

    public var command: RemoteCommand? {
        RemoteCommand(rawValue: cmd.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }
}

public struct RemoteStatus: Equatable, Hashable, Codable, Sendable {
    public let torchOn: Bool
    public let volumePercent: Int
    public let mode: String
    public let playing: String

    public var actionMode: RoutineActionMode? {
        RoutineActionMode(rawValue: mode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    public init(torchOn: Bool, volumePercent: Int, mode: String, playing: String) {
        self.torchOn = torchOn
        self.volumePercent = volumePercent
        self.mode = mode
        self.playing = playing
    }
}

public struct RemoteDevice: Equatable, Hashable, Identifiable, Codable, Sendable {
    public let name: String
    public let ip: String
    public let port: Int

    public var id: String { "\(ip):\(port)" }

    public init(name: String, ip: String, port: Int = RemoteProtocol.wifiHttpPort) {
        self.name = name
        self.ip = ip
        self.port = port
    }
}

public struct DiscoveredBleDevice: Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int

    public init(id: UUID, name: String, rssi: Int) {
        self.id = id
        self.name = name
        self.rssi = rssi
    }
}

public struct QrPairingPayload: Equatable, Hashable, Codable, Sendable {
    public let ip: String
    public let port: Int
    public let pin: String

    public init(ip: String, port: Int = RemoteProtocol.wifiHttpPort, pin: String) {
        self.ip = ip
        self.port = port
        self.pin = pin
    }
}

public enum RemoteProtocol {
    public static let wifiHttpPort = 8765
    public static let wifiDiscoveryPort = 8766
    public static let discoverPing = "TORCHTUBE_DISCOVER"
    public static let discoverPrefix = "TORCHTUBE_HOST"
    public static let btServiceName = "TorchTubeRemote"
    public static let btUuidString = "8f4b2c10-6a9d-4e3b-9c2f-7d1e5a8b4c90"
    public static let bleRequestCharUuidString = "8f4b2c11-6a9d-4e3b-9c2f-7d1e5a8b4c90"
    public static let bleResponseCharUuidString = "8f4b2c12-6a9d-4e3b-9c2f-7d1e5a8b4c90"
    public static let pairingQrPrefix = "torchtube://pair?"

    public static let cmdPing = RemoteCommand.ping.rawValue
    public static let cmdStatus = RemoteCommand.status.rawValue
    public static let cmdStart = RemoteCommand.start.rawValue
    public static let cmdStop = RemoteCommand.stop.rawValue
    public static let cmdTorchOn = RemoteCommand.torchOn.rawValue
    public static let cmdTorchOff = RemoteCommand.torchOff.rawValue
    public static let cmdVolUp = RemoteCommand.volUp.rawValue
    public static let cmdVolDown = RemoteCommand.volDown.rawValue
    public static let cmdSetVol = RemoteCommand.setVol.rawValue
    public static let cmdPrevTrack = RemoteCommand.prevTrack.rawValue
    public static let cmdNextTrack = RemoteCommand.nextTrack.rawValue
    public static let cmdSetMode = RemoteCommand.setMode.rawValue
    public static let cmdSetSchedule = RemoteCommand.setSchedule.rawValue

    private static let formUnreserved: Set<UInt8> = {
        var set = Set<UInt8>()
        for b in UInt8(ascii: "A")...UInt8(ascii: "Z") { set.insert(b) }
        for b in UInt8(ascii: "a")...UInt8(ascii: "z") { set.insert(b) }
        for b in UInt8(ascii: "0")...UInt8(ascii: "9") { set.insert(b) }
        set.insert(UInt8(ascii: "."))
        set.insert(UInt8(ascii: "-"))
        set.insert(UInt8(ascii: "*"))
        set.insert(UInt8(ascii: "_"))
        return set
    }()

    public static func formUrlEncode(_ value: String) -> String {
        var out = String()
        out.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if byte == UInt8(ascii: " ") {
                out.append("+")
            } else if formUnreserved.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out.append(String(format: "%%%02X", byte))
            }
        }
        return out
    }

    public static func formUrlDecode(_ value: String) -> String? {
        let withSpaces = value.replacingOccurrences(of: "+", with: " ")
        return withSpaces.removingPercentEncoding
    }

    public static func encode(_ request: RemoteRequest) -> String {
        var parts: [String] = [
            "pin=\(formUrlEncode(request.pin))",
            "cmd=\(formUrlEncode(request.cmd))"
        ]
        for key in request.params.keys.sorted() {
            if let val = request.params[key] {
                parts.append("\(formUrlEncode(key))=\(formUrlEncode(val))")
            }
        }
        return parts.joined(separator: "&")
    }

    public static func decode(_ rawQueryOrPath: String) -> RemoteRequest? {
        let trimmed = rawQueryOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: String
        if let qIdx = trimmed.firstIndex(of: "?") {
            query = String(trimmed[trimmed.index(after: qIdx)...])
        } else {
            query = trimmed
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }

        var map: [String: String] = [:]
        for pairSub in query.split(separator: "&", omittingEmptySubsequences: false) {
            let pair = String(pairSub)
            guard let eqIdx = pair.firstIndex(of: "="), eqIdx > pair.startIndex else {
                continue
            }
            let rawKey = String(pair[..<eqIdx])
            let rawVal = String(pair[pair.index(after: eqIdx)...])
            guard let key = formUrlDecode(rawKey), let value = formUrlDecode(rawVal) else {
                continue
            }
            map[key] = value
        }

        let cmd = (map.removeValue(forKey: "cmd") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if cmd.isEmpty {
            return nil
        }
        let pin = (map.removeValue(forKey: "pin") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return RemoteRequest(pin: pin, cmd: cmd, params: map)
    }

    public static func validatePin(expectedPin: String, providedPin: String) -> Bool {
        let expected = expectedPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let provided = providedPin.trimmingCharacters(in: .whitespacesAndNewlines)
        return !expected.isEmpty && expected == provided
    }

    public static func isValidPin(_ pin: String) -> Bool {
        let scalars = pin.unicodeScalars
        guard (4...8).contains(pin.count) else { return false }
        return scalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
    }

    public static func buildPairingQr(ip: String, port: Int = wifiHttpPort, pin: String) -> String {
        let encodedIp = formUrlEncode(ip.trimmingCharacters(in: .whitespacesAndNewlines))
        let encodedPin = formUrlEncode(pin.trimmingCharacters(in: .whitespacesAndNewlines))
        return "\(pairingQrPrefix)ip=\(encodedIp)&port=\(port)&pin=\(encodedPin)"
    }

    public static func parsePairingQr(_ raw: String) -> QrPairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefixRange = trimmed.range(of: pairingQrPrefix, options: [.anchored, .caseInsensitive]) else {
            return nil
        }
        let query = String(trimmed[prefixRange.upperBound...])
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }

        var map: [String: String] = [:]
        for pairSub in query.split(separator: "&", omittingEmptySubsequences: false) {
            let pair = String(pairSub)
            guard let eqIdx = pair.firstIndex(of: "="), eqIdx > pair.startIndex else {
                continue
            }
            let rawKey = String(pair[..<eqIdx])
            let rawVal = String(pair[pair.index(after: eqIdx)...])
            guard let key = formUrlDecode(rawKey)?.lowercased(),
                  let value = formUrlDecode(rawVal) else {
                continue
            }
            map[key] = value
        }

        let ip = (map["ip"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = (map["pin"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if ip.isEmpty || pin.isEmpty {
            return nil
        }

        let port: Int
        if let portRaw = map["port"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsedPort = Int(portRaw),
           (1...65535).contains(parsedPort) {
            port = parsedPort
        } else {
            port = wifiHttpPort
        }

        return QrPairingPayload(ip: ip, port: port, pin: pin)
    }

    public static func parseStatusReply(_ reply: String) -> [String: String] {
        let prefix = "OK:STATUS:"
        guard reply.hasPrefix(prefix) else { return [:] }
        let payload = String(reply.dropFirst(prefix.count))
        var map: [String: String] = [:]
        for entrySub in payload.split(separator: "|", omittingEmptySubsequences: false) {
            let entry = String(entrySub)
            guard let eqIdx = entry.firstIndex(of: "="), eqIdx > entry.startIndex else {
                continue
            }
            let key = String(entry[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(entry[entry.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            map[key] = value
        }
        return map
    }

    public static func parseStatusResponse(_ response: String) -> RemoteStatus? {
        let map = parseStatusReply(response)
        guard !map.isEmpty else { return nil }
        let torchRaw = (map["torch"] ?? "").uppercased()
        let torchOn = torchRaw == "ON"
        let volumePercent = min(max(Int(map["vol"] ?? "") ?? 0, 0), 100)
        let mode = (map["mode"] ?? "").isEmpty ? RoutineActionMode.both.rawValue : (map["mode"] ?? RoutineActionMode.both.rawValue)
        let playing = (map["playing"] ?? "").isEmpty ? "Idle" : (map["playing"] ?? "Idle")
        return RemoteStatus(
            torchOn: torchOn,
            volumePercent: volumePercent,
            mode: mode,
            playing: playing
        )
    }
}
