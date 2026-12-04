import Foundation
import Combine
import Network
import CoreBluetooth
import Darwin

public struct RemoteHostStatus: Equatable, Sendable {
    public var isTorchOn: Bool
    public var volumePercent: Int
    public var routineActionMode: RoutineActionMode
    public var nowPlayingTitle: String

    public init(
        isTorchOn: Bool = false,
        volumePercent: Int = 70,
        routineActionMode: RoutineActionMode = .both,
        nowPlayingTitle: String = "Idle"
    ) {
        self.isTorchOn = isTorchOn
        self.volumePercent = volumePercent
        self.routineActionMode = routineActionMode
        self.nowPlayingTitle = nowPlayingTitle
    }
}

public struct RemoteScheduleUpdate: Equatable, Sendable {
    public var startEnabled: Bool?
    public var startHour: Int?
    public var startMinute: Int?
    public var stopEnabled: Bool?
    public var stopHour: Int?
    public var stopMinute: Int?

    public init(
        startEnabled: Bool? = nil,
        startHour: Int? = nil,
        startMinute: Int? = nil,
        stopEnabled: Bool? = nil,
        stopHour: Int? = nil,
        stopMinute: Int? = nil
    ) {
        self.startEnabled = startEnabled
        self.startHour = startHour
        self.startMinute = startMinute
        self.stopEnabled = stopEnabled
        self.stopHour = stopHour
        self.stopMinute = stopMinute
    }
}

public protocol RemoteHostDelegate: AnyObject {
    func remoteHostCurrentStatus() -> RemoteHostStatus
    func remoteHostStartRoutine()
    func remoteHostStopRoutine()
    func remoteHostSetTorch(_ enabled: Bool) -> Bool
    func remoteHostAdjustVolume(raise: Bool) -> Int
    func remoteHostSetVolumePercent(_ percent: Int) -> Int
    func remoteHostPreviousTrack() -> String?
    func remoteHostNextTrack() -> String?
    func remoteHostSetMode(_ mode: RoutineActionMode)
    func remoteHostUpdateSchedule(_ update: RemoteScheduleUpdate)
}

public final class ClosureRemoteHostHandler: RemoteHostDelegate {
    public var statusProvider: () -> RemoteHostStatus
    public var onStartRoutine: () -> Void
    public var onStopRoutine: () -> Void
    public var onSetTorch: (Bool) -> Bool
    public var onAdjustVolume: (Bool) -> Int
    public var onSetVolumePercent: (Int) -> Int
    public var onPreviousTrack: () -> String?
    public var onNextTrack: () -> String?
    public var onSetMode: (RoutineActionMode) -> Void
    public var onUpdateSchedule: (RemoteScheduleUpdate) -> Void

    public init(
        statusProvider: @escaping () -> RemoteHostStatus = { RemoteHostStatus() },
        onStartRoutine: @escaping () -> Void = {},
        onStopRoutine: @escaping () -> Void = {},
        onSetTorch: @escaping (Bool) -> Bool = { _ in true },
        onAdjustVolume: @escaping (Bool) -> Int = { _ in 70 },
        onSetVolumePercent: @escaping (Int) -> Int = { min(max($0, 0), 100) },
        onPreviousTrack: @escaping () -> String? = { nil },
        onNextTrack: @escaping () -> String? = { nil },
        onSetMode: @escaping (RoutineActionMode) -> Void = { _ in },
        onUpdateSchedule: @escaping (RemoteScheduleUpdate) -> Void = { _ in }
    ) {
        self.statusProvider = statusProvider
        self.onStartRoutine = onStartRoutine
        self.onStopRoutine = onStopRoutine
        self.onSetTorch = onSetTorch
        self.onAdjustVolume = onAdjustVolume
        self.onSetVolumePercent = onSetVolumePercent
        self.onPreviousTrack = onPreviousTrack
        self.onNextTrack = onNextTrack
        self.onSetMode = onSetMode
        self.onUpdateSchedule = onUpdateSchedule
    }

    public func remoteHostCurrentStatus() -> RemoteHostStatus { statusProvider() }
    public func remoteHostStartRoutine() { onStartRoutine() }
    public func remoteHostStopRoutine() { onStopRoutine() }
    public func remoteHostSetTorch(_ enabled: Bool) -> Bool { onSetTorch(enabled) }
    public func remoteHostAdjustVolume(raise: Bool) -> Int { onAdjustVolume(raise) }
    public func remoteHostSetVolumePercent(_ percent: Int) -> Int { onSetVolumePercent(percent) }
    public func remoteHostPreviousTrack() -> String? { onPreviousTrack() }
    public func remoteHostNextTrack() -> String? { onNextTrack() }
    public func remoteHostSetMode(_ mode: RoutineActionMode) { onSetMode(mode) }
    public func remoteHostUpdateSchedule(_ update: RemoteScheduleUpdate) { onUpdateSchedule(update) }
}

public final class RemoteServer: NSObject, ObservableObject {
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var localWifiIp: String = "Unavailable"
    @Published public private(set) var bleAdvertising: Bool = false
    @Published public private(set) var lastError: String?

    public weak var delegate: RemoteHostDelegate?

    private let expectedPinProvider: () -> String
    private let deviceModel: String
    private let dispatchDelegateOnMain: Bool

    private let serverQueue = DispatchQueue(label: "com.torchtube.automator.remoteServer", qos: .utility)
    private let bleQueue = DispatchQueue(label: "com.torchtube.automator.remoteServer.ble", qos: .utility)
    private let stateLock = NSLock()
    private var active = false

    private var httpListener: NWListener?
    private var udpSource: DispatchSourceRead?

    private var peripheralManager: CBPeripheralManager?
    private var requestCharacteristic: CBMutableCharacteristic?
    private var responseCharacteristic: CBMutableCharacteristic?
    private var bleServiceAdded = false
    private var centralWriteBuffers: [UUID: Data] = [:]
    private var latestResponseData: Data = Data("OK:IDLE\n".utf8)
    private var pendingNotifications: [(central: CBCentral, data: Data)] = []

    private static let serviceCBUUID = CBUUID(string: RemoteProtocol.btUuidString)
    private static let requestCharCBUUID = CBUUID(string: RemoteProtocol.bleRequestCharUuidString)
    private static let responseCharCBUUID = CBUUID(string: RemoteProtocol.bleResponseCharUuidString)
    private static let maxHttpRequestBytes = 16_384
    private static let maxBleWriteBufferBytes = 8_192
    private static let maxPendingNotifications = 16

    public init(
        expectedPinProvider: @escaping () -> String,
        deviceModel: String = RemoteServer.defaultDeviceModel(),
        delegate: RemoteHostDelegate? = nil,
        dispatchDelegateOnMain: Bool = true
    ) {
        self.expectedPinProvider = expectedPinProvider
        self.deviceModel = deviceModel
        self.delegate = delegate
        self.dispatchDelegateOnMain = dispatchDelegateOnMain
        super.init()
    }

    public convenience init(
        prefs: Prefs,
        deviceModel: String = RemoteServer.defaultDeviceModel(),
        delegate: RemoteHostDelegate? = nil,
        dispatchDelegateOnMain: Bool = true
    ) {
        self.init(
            expectedPinProvider: { prefs.remotePin },
            deviceModel: deviceModel,
            delegate: delegate,
            dispatchDelegateOnMain: dispatchDelegateOnMain
        )
    }

    deinit {
        let snapshot: (NWListener?, DispatchSourceRead?, CBPeripheralManager?) = stateLock.locked {
            active = false
            let listener = httpListener
            let source = udpSource
            let pm = peripheralManager
            httpListener = nil
            udpSource = nil
            peripheralManager = nil
            requestCharacteristic = nil
            responseCharacteristic = nil
            bleServiceAdded = false
            return (listener, source, pm)
        }
        Self.teardownTransports(
            serverQueue: serverQueue,
            bleQueue: bleQueue,
            httpListener: snapshot.0,
            udpSource: snapshot.1,
            peripheralManager: snapshot.2
        )
    }

    public static func defaultDeviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
        let trimmed = machine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "iPhone" : trimmed
    }

    public static func getLocalWifiIp() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return "Unavailable"
        }
        defer { freeifaddrs(ifaddr) }

        var en0ActiveIp: String?
        var otherEnIp: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            ptr = current.pointee.ifa_next

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp && !isLoopback else { continue }

            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  let cName = current.pointee.ifa_name else {
                continue
            }

            let name = String(cString: cName)
            // Skip cellular, VPN tunnels, AWDL, and loopback interfaces
            if name.hasPrefix("pdp_ip") || name.hasPrefix("utun") || name.hasPrefix("awdl") || name.hasPrefix("lo") {
                continue
            }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }

            let ip = String(cString: hostname)
            guard !ip.isEmpty, ip != "127.0.0.1", !ip.hasPrefix("169.254.") else {
                continue
            }

            if name == "en0" {
                if (flags & IFF_RUNNING) != 0 || en0ActiveIp == nil {
                    en0ActiveIp = ip
                    if (flags & IFF_RUNNING) != 0 {
                        return ip
                    }
                }
            } else if name.hasPrefix("en"), otherEnIp == nil {
                otherEnIp = ip
            }
        }

        return en0ActiveIp ?? otherEnIp ?? "Unavailable"
    }

    public static func handleRequest(
        _ raw: String,
        expectedPin: String,
        deviceModel: String = defaultDeviceModel(),
        handler: RemoteHostDelegate?
    ) -> String {
        guard let req = RemoteProtocol.decode(raw) else {
            return "ERR:INVALID_REQUEST"
        }
        guard RemoteProtocol.validatePin(expectedPin: expectedPin, providedPin: req.pin) else {
            return "ERR:BAD_PIN"
        }

        switch req.cmd {
        case RemoteProtocol.cmdPing:
            return "OK:PONG:\(deviceModel)"

        case RemoteProtocol.cmdStatus:
            let status = handler?.remoteHostCurrentStatus() ?? RemoteHostStatus()
            let torch = status.isTorchOn ? "ON" : "OFF"
            let vol = min(max(status.volumePercent, 0), 100)
            let mode = status.routineActionMode.rawValue
            let sanitizedPlaying = status.nowPlayingTitle
                .replacingOccurrences(of: "|", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            let playing = sanitizedPlaying.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Idle"
                : sanitizedPlaying
            return "OK:STATUS:torch=\(torch)|vol=\(vol)|mode=\(mode)|playing=\(playing)"

        case RemoteProtocol.cmdStart:
            handler?.remoteHostStartRoutine()
            return "OK:STARTED"

        case RemoteProtocol.cmdStop:
            handler?.remoteHostStopRoutine()
            return "OK:STOPPED"

        case RemoteProtocol.cmdTorchOn:
            let ok = handler?.remoteHostSetTorch(true) ?? false
            return ok ? "OK:TORCH_ON" : "ERR:TORCH_FAILED"

        case RemoteProtocol.cmdTorchOff:
            let ok = handler?.remoteHostSetTorch(false) ?? false
            return ok ? "OK:TORCH_OFF" : "ERR:TORCH_FAILED"

        case RemoteProtocol.cmdVolUp:
            let vol = min(max(handler?.remoteHostAdjustVolume(raise: true) ?? 0, 0), 100)
            return "OK:VOL:\(vol)%"

        case RemoteProtocol.cmdVolDown:
            let vol = min(max(handler?.remoteHostAdjustVolume(raise: false) ?? 0, 0), 100)
            return "OK:VOL:\(vol)%"

        case RemoteProtocol.cmdSetVol:
            guard let rawPct = req.params["percent"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let pct = Int(rawPct) else {
                return "ERR:INVALID_VOLUME"
            }
            let updated = min(max(handler?.remoteHostSetVolumePercent(pct) ?? pct, 0), 100)
            return "OK:VOL:\(updated)%"

        case RemoteProtocol.cmdPrevTrack:
            if let title = handler?.remoteHostPreviousTrack() {
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Previous" : title
                return "OK:TRACK:\(clean)"
            }
            return "ERR:NO_PLAYLIST"

        case RemoteProtocol.cmdNextTrack:
            if let title = handler?.remoteHostNextTrack() {
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Next" : title
                return "OK:TRACK:\(clean)"
            }
            return "ERR:NO_PLAYLIST"

        case RemoteProtocol.cmdSetMode:
            let modeName = (req.params["mode"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            guard let mode = RoutineActionMode(rawValue: modeName) else {
                return "ERR:INVALID_MODE"
            }
            handler?.remoteHostSetMode(mode)
            return "OK:MODE:\(mode.rawValue)"

        case RemoteProtocol.cmdSetSchedule:
            let update = RemoteScheduleUpdate(
                startEnabled: parseStrictBool(req.params["startEnabled"]),
                startHour: req.params["startHour"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) },
                startMinute: req.params["startMinute"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) },
                stopEnabled: parseStrictBool(req.params["stopEnabled"]),
                stopHour: req.params["stopHour"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) },
                stopMinute: req.params["stopMinute"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            )
            handler?.remoteHostUpdateSchedule(update)
            return "OK:SCHEDULED"

        default:
            return "ERR:UNKNOWN_CMD"
        }
    }

    private static func parseStrictBool(_ raw: String?) -> Bool? {
        guard let raw else { return nil }
        switch raw {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    public func start() {
        let shouldStart: Bool = stateLock.locked {
            if active { return false }
            active = true
            return true
        }
        guard shouldStart else { return }

        let ip = Self.getLocalWifiIp()
        updateMainState {
            self.localWifiIp = ip
            self.lastError = nil
            self.isRunning = true
        }

        startHttpServer()
        startUdpDiscoveryResponder()
        startBlePeripheral()
    }

    public func stop() {
        let snapshot: (Bool, NWListener?, DispatchSourceRead?, CBPeripheralManager?) = stateLock.locked {
            if !active {
                return (false, nil, nil, nil)
            }
            active = false
            let listener = httpListener
            let source = udpSource
            let pm = peripheralManager
            httpListener = nil
            udpSource = nil
            requestCharacteristic = nil
            responseCharacteristic = nil
            bleServiceAdded = false
            return (true, listener, source, pm)
        }
        guard snapshot.0 else { return }

        Self.teardownTransports(
            serverQueue: serverQueue,
            bleQueue: bleQueue,
            httpListener: snapshot.1,
            udpSource: snapshot.2,
            peripheralManager: snapshot.3
        )

        bleQueue.async { [weak self] in
            guard let self else { return }
            self.centralWriteBuffers.removeAll()
            self.pendingNotifications.removeAll()
        }

        updateMainState {
            self.isRunning = false
            self.bleAdvertising = false
        }
    }

    private static func teardownTransports(
        serverQueue: DispatchQueue,
        bleQueue: DispatchQueue,
        httpListener: NWListener?,
        udpSource: DispatchSourceRead?,
        peripheralManager: CBPeripheralManager?
    ) {
        if httpListener != nil || udpSource != nil {
            serverQueue.async {
                httpListener?.cancel()
                udpSource?.cancel()
            }
        }

        if let pm = peripheralManager {
            bleQueue.async {
                pm.delegate = nil
                if pm.isAdvertising {
                    pm.stopAdvertising()
                }
                pm.removeAllServices()
            }
        }
    }

    public func refreshLocalIp() {
        let ip = Self.getLocalWifiIp()
        updateMainState {
            self.localWifiIp = ip
        }
    }

    private func isActive() -> Bool {
        stateLock.locked { active }
    }

    private func updateMainState(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func processIncomingRequest(_ raw: String) -> String {
        guard isActive() else {
            return "ERR:SERVER_STOPPED"
        }
        let pin = expectedPinProvider()
        let handler = delegate
        if dispatchDelegateOnMain && !Thread.isMainThread {
            return DispatchQueue.main.sync { [deviceModel] in
                Self.handleRequest(raw, expectedPin: pin, deviceModel: deviceModel, handler: handler)
            }
        }
        return Self.handleRequest(raw, expectedPin: pin, deviceModel: deviceModel, handler: handler)
    }

    // MARK: - HTTP Server (NWListener :8765)

    private func startHttpServer() {
        serverQueue.async { [weak self] in
            guard let self, self.isActive() else { return }
            guard let port = NWEndpoint.Port(rawValue: UInt16(RemoteProtocol.wifiHttpPort)) else { return }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let listener = try NWListener(using: params, on: port)
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .failed(let error):
                        self.updateMainState {
                            self.lastError = "HTTP listener failed: \(error.localizedDescription)"
                        }
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.handleHttpConnection(connection)
                }
                let stored = self.stateLock.locked { () -> Bool in
                    guard self.active else { return false }
                    self.httpListener?.cancel()
                    self.httpListener = listener
                    return true
                }
                guard stored else {
                    listener.cancel()
                    return
                }
                listener.start(queue: self.serverQueue)
            } catch {
                self.updateMainState {
                    self.lastError = "Failed to bind HTTP :\(RemoteProtocol.wifiHttpPort): \(error.localizedDescription)"
                }
            }
        }
    }

    private func handleHttpConnection(_ connection: NWConnection) {
        var buffer = Data()
        var completed = false

        let timeoutWork = DispatchWorkItem {
            if !completed {
                completed = true
                connection.cancel()
            }
        }
        serverQueue.asyncAfter(deadline: .now() + 3.0, execute: timeoutWork)

        func finishWithResponse(_ responseText: String) {
            guard !completed else { return }
            completed = true
            timeoutWork.cancel()

            let bodyData = Data(responseText.utf8)
            let headers = "HTTP/1.1 200 OK\r\n" +
                "Content-Type: text/plain; charset=utf-8\r\n" +
                "Content-Length: \(bodyData.count)\r\n" +
                "Connection: close\r\n\r\n"
            var payload = Data(headers.utf8)
            payload.append(bodyData)

            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
                guard let self, !completed else { return }

                if let data, !data.isEmpty {
                    buffer.append(data)
                }

                if buffer.count > Self.maxHttpRequestBytes {
                    completed = true
                    timeoutWork.cancel()
                    connection.cancel()
                    return
                }

                let crlf = Data("\r\n".utf8)
                let lf = Data("\n".utf8)
                let lineEndRange = buffer.range(of: crlf) ?? (isComplete ? buffer.range(of: lf) : nil)

                if let range = lineEndRange {
                    let firstLineData = buffer.subdata(in: 0..<range.lowerBound)
                    let firstLine = String(data: firstLineData, encoding: .utf8) ?? ""
                    let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
                    let path = parts.count >= 2 ? String(parts[1]) : ""
                    let responseBody = self.processIncomingRequest(path)
                    finishWithResponse(responseBody)
                    return
                }

                if error != nil || isComplete {
                    if !buffer.isEmpty, let text = String(data: buffer, encoding: .utf8) {
                        let firstLine = text.components(separatedBy: .newlines).first ?? ""
                        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
                        let path = parts.count >= 2 ? String(parts[1]) : ""
                        let responseBody = self.processIncomingRequest(path)
                        finishWithResponse(responseBody)
                    } else {
                        completed = true
                        timeoutWork.cancel()
                        connection.cancel()
                    }
                    return
                }

                receiveNext()
            }
        }

        connection.start(queue: serverQueue)
        receiveNext()
    }

    // MARK: - UDP Discovery Responder (:8766)

    private func startUdpDiscoveryResponder() {
        serverQueue.async { [weak self] in
            guard let self, self.isActive() else { return }

            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else {
                self.updateMainState {
                    self.lastError = "UDP socket creation failed"
                }
                return
            }

            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

            let currentFlags = fcntl(fd, F_GETFL, 0)
            if currentFlags >= 0 {
                _ = fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
            }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(RemoteProtocol.wifiDiscoveryPort).bigEndian
            addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            guard bindResult == 0 else {
                Darwin.close(fd)
                self.updateMainState {
                    self.lastError = "UDP bind :\(RemoteProtocol.wifiDiscoveryPort) failed"
                }
                return
            }

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: self.serverQueue)
            source.setEventHandler { [weak self] in
                guard let self, self.isActive() else { return }
                var buf = [UInt8](repeating: 0, count: 512)
                while true {
                    var senderAddr = sockaddr_storage()
                    var senderLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                    let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { storagePtr in
                        storagePtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                            recvfrom(fd, &buf, buf.count, 0, saPtr, &senderLen)
                        }
                    }
                    if bytesRead <= 0 {
                        break
                    }
                    let msgData = Data(bytes: buf, count: bytesRead)
                    let msg = (String(data: msgData, encoding: .utf8) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if msg == RemoteProtocol.discoverPing {
                        let ip = Self.getLocalWifiIp()
                        let payload = "\(RemoteProtocol.discoverPrefix)|\(self.deviceModel)|\(ip)|\(RemoteProtocol.wifiHttpPort)"
                        let replyBytes = Array(payload.utf8)
                        _ = withUnsafePointer(to: &senderAddr) { storagePtr in
                            storagePtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                                sendto(fd, replyBytes, replyBytes.count, 0, saPtr, senderLen)
                            }
                        }
                    }
                }
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }
            let stored = self.stateLock.locked { () -> Bool in
                guard self.active else { return false }
                self.udpSource?.cancel()
                self.udpSource = source
                return true
            }
            guard stored else {
                source.cancel()
                return
            }
            source.resume()
        }
    }

    // MARK: - CoreBluetooth BLE GATT Peripheral

    private func startBlePeripheral() {
        bleQueue.async { [weak self] in
            guard let self, self.isActive() else { return }
            let existing = self.stateLock.locked { self.peripheralManager }
            if existing == nil {
                let pm = CBPeripheralManager(delegate: self, queue: self.bleQueue)
                let stored = self.stateLock.locked { () -> Bool in
                    guard self.active else { return false }
                    self.peripheralManager = pm
                    return true
                }
                if !stored {
                    pm.delegate = nil
                }
            } else if let pm = existing {
                pm.delegate = self
                if pm.state == .poweredOn {
                    self.configureAndAdvertiseBleService(on: pm)
                }
            }
        }
    }

    private func configureAndAdvertiseBleService(on peripheral: CBPeripheralManager) {
        guard peripheral.state == .poweredOn else { return }

        enum BleConfigAction {
            case inactive
            case addService(CBMutableService)
            case startAdvertising
            case none
        }

        let action: BleConfigAction = stateLock.locked {
            guard active else { return .inactive }
            if !bleServiceAdded {
                let reqChar = CBMutableCharacteristic(
                    type: Self.requestCharCBUUID,
                    properties: [.write, .writeWithoutResponse],
                    value: nil,
                    permissions: [.writeable]
                )
                let respChar = CBMutableCharacteristic(
                    type: Self.responseCharCBUUID,
                    properties: [.read, .notify],
                    value: nil,
                    permissions: [.readable]
                )
                let service = CBMutableService(type: Self.serviceCBUUID, primary: true)
                service.characteristics = [reqChar, respChar]
                self.requestCharacteristic = reqChar
                self.responseCharacteristic = respChar
                self.bleServiceAdded = true
                return .addService(service)
            }
            return peripheral.isAdvertising ? .none : .startAdvertising
        }

        switch action {
        case .inactive, .none:
            break
        case .addService(let service):
            peripheral.add(service)
        case .startAdvertising:
            peripheral.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [Self.serviceCBUUID],
                CBAdvertisementDataLocalNameKey: RemoteProtocol.btServiceName
            ])
        }
    }

    private func flushPendingBleNotifications(on peripheral: CBPeripheralManager) {
        guard let respChar = responseCharacteristic else { return }
        while !pendingNotifications.isEmpty {
            let next = pendingNotifications[0]
            let sent = peripheral.updateValue(next.data, for: respChar, onSubscribedCentrals: [next.central])
            if sent {
                pendingNotifications.removeFirst()
            } else {
                break
            }
        }
    }
}

extension RemoteServer: CBPeripheralManagerDelegate {
    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state == .poweredOn && isActive() {
            configureAndAdvertiseBleService(on: peripheral)
        } else {
            updateMainState {
                self.bleAdvertising = false
            }
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard error == nil, isActive(), peripheral.state == .poweredOn else { return }
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [Self.serviceCBUUID],
            CBAdvertisementDataLocalNameKey: RemoteProtocol.btServiceName
        ])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        let advertising = (error == nil) && isActive() && peripheral.isAdvertising
        updateMainState {
            self.bleAdvertising = advertising
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard request.characteristic.uuid == Self.responseCharCBUUID else {
            peripheral.respond(to: request, withResult: .attributeNotFound)
            return
        }
        if request.offset > latestResponseData.count {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = latestResponseData.subdata(in: request.offset..<latestResponseData.count)
        peripheral.respond(to: request, withResult: .success)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let firstRequest = requests.first else { return }
        var handledAny = false

        for req in requests {
            guard req.characteristic.uuid == Self.requestCharCBUUID else { continue }
            handledAny = true
            guard let chunk = req.value, !chunk.isEmpty else { continue }

            let centralId = req.central.identifier
            var buffer = centralWriteBuffers[centralId] ?? Data()
            buffer.append(chunk)

            if buffer.count > Self.maxBleWriteBufferBytes {
                centralWriteBuffers[centralId] = Data()
                let errData = Data("ERR:INVALID_REQUEST\n".utf8)
                latestResponseData = errData
                enqueueNotification(errData, for: req.central, on: peripheral)
                continue
            }

            while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: 0..<newlineIdx)
                let nextStart = buffer.index(after: newlineIdx)
                if nextStart < buffer.endIndex {
                    buffer = buffer.subdata(in: nextStart..<buffer.endIndex)
                } else {
                    buffer = Data()
                }

                let rawLine = (String(data: lineData, encoding: .utf8) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let response = processIncomingRequest(rawLine)
                let responseData = Data((response + "\n").utf8)
                latestResponseData = responseData
                enqueueNotification(responseData, for: req.central, on: peripheral)
            }

            centralWriteBuffers[centralId] = buffer
        }

        peripheral.respond(to: firstRequest, withResult: handledAny ? .success : .attributeNotFound)
    }

    private func enqueueNotification(_ data: Data, for central: CBCentral, on peripheral: CBPeripheralManager) {
        guard let respChar = responseCharacteristic else { return }
        respChar.value = data
        if pendingNotifications.isEmpty {
            let sent = peripheral.updateValue(data, for: respChar, onSubscribedCentrals: [central])
            if !sent {
                pendingNotifications.append((central: central, data: data))
            }
        } else {
            if pendingNotifications.count >= Self.maxPendingNotifications {
                pendingNotifications.removeFirst()
            }
            pendingNotifications.append((central: central, data: data))
            flushPendingBleNotifications(on: peripheral)
        }
    }

    public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        flushPendingBleNotifications(on: peripheral)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        centralWriteBuffers.removeValue(forKey: central.identifier)
        pendingNotifications.removeAll { $0.central.identifier == central.identifier }
    }
}

private extension NSLock {
    func locked<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
