import Foundation
import Combine
import CoreBluetooth
import Darwin

public final class RemoteClient: NSObject, ObservableObject {
    public static let shared = RemoteClient()

    @Published public private(set) var discoveredBleDevices: [DiscoveredBleDevice] = []
    @Published public private(set) var isScanningBle: Bool = false
    @Published public private(set) var bluetoothState: CBManagerState = .unknown
    @Published public private(set) var bleStatusMessage: String?

    private static let serviceCBUUID = CBUUID(string: RemoteProtocol.btUuidString)
    private static let requestCharCBUUID = CBUUID(string: RemoteProtocol.bleRequestCharUuidString)
    private static let responseCharCBUUID = CBUUID(string: RemoteProtocol.bleResponseCharUuidString)
    private static let maxBleResponseBytes = 8_192

    private static let httpSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 5.0
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private let bleQueue = DispatchQueue(label: "com.torchtube.automator.remoteClient.ble", qos: .utility)
    private var centralManager: CBCentralManager?
    private var peripheralsById: [UUID: CBPeripheral] = [:]
    private var deviceRecordsById: [UUID: DiscoveredBleDevice] = [:]
    private var pendingScanAfterPowerOn = false
    private var pendingScanTimeout: TimeInterval = 6.0
    private var scanStopWorkItem: DispatchWorkItem?

    private struct BleTransaction {
        let peripheralId: UUID
        let payload: Data
        let continuation: CheckedContinuation<String, Never>
        var peripheral: CBPeripheral?
        var requestChar: CBCharacteristic?
        var responseChar: CBCharacteristic?
        var writeOffset: Int = 0
        var writeType: CBCharacteristicWriteType = .withResponse
        var responseBuffer: Data = Data()
        var timeoutWorkItem: DispatchWorkItem?
    }

    private var activeTransaction: BleTransaction?

    public override init() {
        super.init()
    }

    // MARK: - Wi-Fi HTTP Client (:8765)

    public static func sendWifi(
        ip: String,
        request: RemoteRequest,
        port: Int = RemoteProtocol.wifiHttpPort
    ) async -> String {
        let cleanIp = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIp.isEmpty else {
            return "ERR:Enter Host IP first"
        }

        let hostComponent: String
        if cleanIp.contains(":") && !cleanIp.hasPrefix("[") {
            hostComponent = "[\(cleanIp)]"
        } else {
            hostComponent = cleanIp
        }

        let query = RemoteProtocol.encode(request)
        guard let url = URL(string: "http://\(hostComponent):\(port)/cmd?\(query)") else {
            return "ERR:Invalid host address"
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 3.0

        do {
            let (data, response) = try await httpSession.data(for: urlRequest)
            let body = (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return body.isEmpty ? "ERR:Empty response" : body
                }
                return body.isEmpty ? "ERR:HTTP_\(http.statusCode)" : body
            }
            return body.isEmpty ? "ERR:Invalid HTTP response" : body
        } catch {
            return "ERR:\(error.localizedDescription)"
        }
    }

    // MARK: - Wi-Fi UDP LAN Discovery (:8766)

    public static func discoverWifiHosts(timeout: TimeInterval = 1.8) async -> [RemoteDevice] {
        let clampedTimeout = max(timeout, 0.2)
        let udpQueue = DispatchQueue(label: "com.torchtube.automator.udpDiscover", qos: .utility)

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            return []
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        final class DiscoveryState {
            var foundOrder: [String] = []
            var foundByIp: [String: RemoteDevice] = [:]
            var finished = false
            var cancelled = false
            var continuation: CheckedContinuation<[RemoteDevice], Never>?
            var source: DispatchSourceRead?
            var timeoutWork: DispatchWorkItem?

            func resumeIfNeeded() {
                if let cont = continuation {
                    continuation = nil
                    let results = foundOrder.compactMap { foundByIp[$0] }
                    cont.resume(returning: results)
                }
            }

            func finishDiscovery(fd: Int32) {
                if !finished {
                    finished = true
                    timeoutWork?.cancel()
                    timeoutWork = nil
                    if let src = source {
                        source = nil
                        src.cancel()
                    } else {
                        Darwin.close(fd)
                    }
                }
                resumeIfNeeded()
            }
        }

        let state = DiscoveryState()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                udpQueue.async {
                    state.continuation = continuation
                    if state.cancelled || state.finished || Task.isCancelled {
                        state.cancelled = true
                        state.finishDiscovery(fd: fd)
                        return
                    }

                    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: udpQueue)
                    state.source = source

                    source.setEventHandler {
                        var buf = [UInt8](repeating: 0, count: 512)
                        while !state.finished {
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
                            let data = Data(bytes: buf, count: bytesRead)
                            let text = (String(data: data, encoding: .utf8) ?? "")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                            if parts.count >= 4 && parts[0] == RemoteProtocol.discoverPrefix {
                                let senderIp = extractIPv4String(from: &senderAddr)
                                let rawIp = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
                                let ip = rawIp.isEmpty || rawIp == "Unavailable" ? senderIp : rawIp
                                guard !ip.isEmpty else { continue }
                                let port = Int(parts[3].trimmingCharacters(in: .whitespacesAndNewlines))
                                    ?? RemoteProtocol.wifiHttpPort
                                let name = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                                let device = RemoteDevice(
                                    name: name.isEmpty ? "TorchTube Host" : name,
                                    ip: ip,
                                    port: (1...65535).contains(port) ? port : RemoteProtocol.wifiHttpPort
                                )
                                if state.foundByIp[ip] == nil {
                                    state.foundOrder.append(ip)
                                }
                                state.foundByIp[ip] = device
                            }
                        }
                    }

                    source.setCancelHandler {
                        Darwin.close(fd)
                    }

                    let work = DispatchWorkItem {
                        state.finishDiscovery(fd: fd)
                    }
                    state.timeoutWork = work
                    source.resume()
                    udpQueue.asyncAfter(deadline: .now() + clampedTimeout, execute: work)

                    let pingBytes = Array(RemoteProtocol.discoverPing.utf8)
                    for targetIp in broadcastAddresses() {
                        var dst = sockaddr_in()
                        dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                        dst.sin_family = sa_family_t(AF_INET)
                        dst.sin_port = UInt16(RemoteProtocol.wifiDiscoveryPort).bigEndian
                        dst.sin_addr = in_addr(s_addr: targetIp)
                        _ = withUnsafePointer(to: &dst) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                                sendto(fd, pingBytes, pingBytes.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }
            }
        } onCancel: {
            udpQueue.async {
                state.cancelled = true
                state.finishDiscovery(fd: fd)
            }
        }
    }

    private static func broadcastAddresses() -> [in_addr_t] {
        var targets: [in_addr_t] = [INADDR_BROADCAST.bigEndian]

        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return targets
        }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            ptr = current.pointee.ifa_next

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  (flags & IFF_BROADCAST) != 0,
                  let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == UInt8(AF_INET),
                  let cName = current.pointee.ifa_name else {
                continue
            }

            let name = String(cString: cName)
            guard name.hasPrefix("en") else { continue }

            let ipAddr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr.s_addr
            }

            var bcastAddr: in_addr_t?
            if let maskPtr = current.pointee.ifa_netmask,
               maskPtr.pointee.sa_family == UInt8(AF_INET) {
                let mask = maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr.s_addr
                }
                if mask != 0 {
                    bcastAddr = ipAddr | ~mask
                }
            } else if let dstPtr = current.pointee.ifa_dstaddr,
                      dstPtr.pointee.sa_family == UInt8(AF_INET) {
                bcastAddr = dstPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr.s_addr
                }
            }

            if let bcast = bcastAddr, bcast != 0, !targets.contains(bcast) {
                targets.append(bcast)
            }
        }

        return targets
    }

    private static func extractIPv4String(from storage: inout sockaddr_storage) -> String {
        guard storage.ss_family == sa_family_t(AF_INET) else { return "" }
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let res = withUnsafePointer(to: &storage) { storagePtr in
            storagePtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                getnameinfo(
                    saPtr,
                    socklen_t(saPtr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
            }
        }
        return res == 0 ? String(cString: hostname) : ""
    }

    // MARK: - CoreBluetooth BLE GATT Central

    public func startBleScan(timeout: TimeInterval = 6.0) {
        let clampedTimeout = max(timeout, 1.0)
        bleQueue.async { [weak self] in
            guard let self else { return }
            let cm = self.ensureCentralManager()
            self.pendingScanTimeout = clampedTimeout

            switch cm.state {
            case .poweredOn:
                self.beginBleScan(on: cm, timeout: clampedTimeout)
            case .unknown, .resetting:
                self.pendingScanAfterPowerOn = true
                self.updateMainState {
                    self.bleStatusMessage = "Initializing Bluetooth..."
                }
            case .poweredOff:
                self.pendingScanAfterPowerOn = false
                self.updateMainState {
                    self.isScanningBle = false
                    self.bleStatusMessage = "Turn Bluetooth ON first"
                }
            case .unauthorized:
                self.pendingScanAfterPowerOn = false
                self.updateMainState {
                    self.isScanningBle = false
                    self.bleStatusMessage = "Bluetooth permission required"
                }
            case .unsupported:
                self.pendingScanAfterPowerOn = false
                self.updateMainState {
                    self.isScanningBle = false
                    self.bleStatusMessage = "Bluetooth LE unsupported on this device"
                }
            @unknown default:
                self.pendingScanAfterPowerOn = false
                self.updateMainState {
                    self.isScanningBle = false
                    self.bleStatusMessage = "Bluetooth unavailable"
                }
            }
        }
    }

    public func stopBleScan() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.pendingScanAfterPowerOn = false
            self.scanStopWorkItem?.cancel()
            self.scanStopWorkItem = nil
            if let cm = self.centralManager, cm.isScanning {
                cm.stopScan()
            }
            self.updateMainState {
                self.isScanningBle = false
            }
        }
    }

    public func clearDiscoveredBleDevices() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.deviceRecordsById.removeAll()
            self.peripheralsById.removeAll()
            self.updateMainState {
                self.discoveredBleDevices = []
            }
        }
    }

    public func sendBle(
        peripheralId: UUID,
        request: RemoteRequest,
        timeout: TimeInterval = 5.0
    ) async -> String {
        let clampedTimeout = max(timeout, 1.0)
        let payload = Data((RemoteProtocol.encode(request) + "\n").utf8)

        return await withCheckedContinuation { continuation in
            bleQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: "ERR:Bluetooth client deallocated")
                    return
                }

                let cm = self.ensureCentralManager()
                guard cm.state == .poweredOn else {
                    let message: String
                    switch cm.state {
                    case .unauthorized:
                        message = "ERR:Bluetooth permission required"
                    case .poweredOff:
                        message = "ERR:Turn Bluetooth ON first"
                    default:
                        message = "ERR:Bluetooth unavailable"
                    }
                    continuation.resume(returning: message)
                    return
                }

                if self.activeTransaction != nil {
                    continuation.resume(returning: "ERR:Bluetooth request already in progress")
                    return
                }

                let target = self.peripheralsById[peripheralId]
                    ?? cm.retrievePeripherals(withIdentifiers: [peripheralId]).first
                guard let peripheral = target else {
                    continuation.resume(returning: "ERR:Select a discovered BLE device")
                    return
                }

                self.peripheralsById[peripheralId] = peripheral
                if cm.isScanning {
                    cm.stopScan()
                    self.updateMainState { self.isScanningBle = false }
                }

                var tx = BleTransaction(
                    peripheralId: peripheralId,
                    payload: payload,
                    continuation: continuation,
                    peripheral: peripheral
                )

                let timeoutWork = DispatchWorkItem { [weak self] in
                    self?.completeActiveTransaction(with: "ERR:Bluetooth timeout")
                }
                tx.timeoutWorkItem = timeoutWork
                self.activeTransaction = tx
                self.bleQueue.asyncAfter(deadline: .now() + clampedTimeout, execute: timeoutWork)

                peripheral.delegate = self
                cm.connect(peripheral, options: nil)
            }
        }
    }

    private func ensureCentralManager() -> CBCentralManager {
        if let existing = centralManager {
            return existing
        }
        let cm = CBCentralManager(delegate: self, queue: bleQueue)
        centralManager = cm
        return cm
    }

    private func beginBleScan(on cm: CBCentralManager, timeout: TimeInterval) {
        pendingScanAfterPowerOn = false
        scanStopWorkItem?.cancel()
        deviceRecordsById.removeAll()
        updateMainState {
            self.discoveredBleDevices = []
            self.isScanningBle = true
            self.bleStatusMessage = "Scanning for TorchTube BLE hosts..."
        }

        cm.scanForPeripherals(
            withServices: [Self.serviceCBUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        let stopWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let cm = self.centralManager, cm.isScanning {
                cm.stopScan()
            }
            let count = self.deviceRecordsById.count
            self.updateMainState {
                self.isScanningBle = false
                self.bleStatusMessage = count == 0
                    ? "No TorchTube BLE hosts found nearby"
                    : "Found \(count) TorchTube BLE host(s)"
            }
        }
        scanStopWorkItem = stopWork
        bleQueue.asyncAfter(deadline: .now() + timeout, execute: stopWork)
    }

    private func completeActiveTransaction(with result: String) {
        guard let tx = activeTransaction else { return }
        activeTransaction = nil
        tx.timeoutWorkItem?.cancel()
        if let peripheral = tx.peripheral, let cm = centralManager {
            cm.cancelPeripheralConnection(peripheral)
        }
        tx.continuation.resume(returning: result)
    }

    private func sendNextPayloadChunk(on peripheral: CBPeripheral) {
        guard var tx = activeTransaction, let reqChar = tx.requestChar else { return }

        if tx.writeOffset >= tx.payload.count {
            return
        }

        let maxLen = max(peripheral.maximumWriteValueLength(for: tx.writeType), 20)
        let remaining = tx.payload.count - tx.writeOffset
        let chunkLen = min(maxLen, remaining)
        let startIdx = tx.payload.index(tx.payload.startIndex, offsetBy: tx.writeOffset)
        let endIdx = tx.payload.index(startIdx, offsetBy: chunkLen)
        let chunk = Data(tx.payload[startIdx..<endIdx])

        tx.writeOffset += chunkLen
        activeTransaction = tx

        peripheral.writeValue(chunk, for: reqChar, type: tx.writeType)

        if tx.writeType == .withoutResponse && tx.writeOffset < tx.payload.count {
            bleQueue.async { [weak self] in
                self?.sendNextPayloadChunk(on: peripheral)
            }
        }
    }

    private func updateMainState(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}

extension RemoteClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        updateMainState {
            self.bluetoothState = state
        }

        if state == .poweredOn && pendingScanAfterPowerOn {
            beginBleScan(on: central, timeout: pendingScanTimeout)
        } else if state != .poweredOn {
            if activeTransaction != nil {
                completeActiveTransaction(with: "ERR:Bluetooth unavailable")
            }
            if isScanningBle {
                updateMainState {
                    self.isScanningBle = false
                }
            }
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let devName = (advName?.isEmpty == false ? advName : nil)
            ?? peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "TorchTube BLE Host"

        let record = DiscoveredBleDevice(
            id: peripheral.identifier,
            name: devName,
            rssi: RSSI.intValue
        )
        peripheralsById[peripheral.identifier] = peripheral
        deviceRecordsById[peripheral.identifier] = record

        let sorted = deviceRecordsById.values.sorted { lhs, rhs in
            if lhs.name != rhs.name {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        updateMainState {
            self.discoveredBleDevices = sorted
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let tx = activeTransaction, tx.peripheralId == peripheral.identifier else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.delegate = self
        peripheral.discoverServices([Self.serviceCBUUID])
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard let tx = activeTransaction, tx.peripheralId == peripheral.identifier else { return }
        completeActiveTransaction(with: "ERR:\(error?.localizedDescription ?? "Bluetooth connection failed")")
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard let tx = activeTransaction, tx.peripheralId == peripheral.identifier else { return }
        completeActiveTransaction(with: "ERR:\(error?.localizedDescription ?? "Bluetooth disconnected")")
    }
}

extension RemoteClient: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let tx = activeTransaction, tx.peripheralId == peripheral.identifier else { return }
        if let error {
            completeActiveTransaction(with: "ERR:\(error.localizedDescription)")
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceCBUUID }) else {
            completeActiveTransaction(with: "ERR:TorchTube BLE service not found")
            return
        }
        peripheral.discoverCharacteristics([Self.requestCharCBUUID, Self.responseCharCBUUID], for: service)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard var tx = activeTransaction, tx.peripheralId == peripheral.identifier else { return }
        if let error {
            completeActiveTransaction(with: "ERR:\(error.localizedDescription)")
            return
        }

        let chars = service.characteristics ?? []
        let reqChar = chars.first(where: { $0.uuid == Self.requestCharCBUUID })
        let respChar = chars.first(where: { $0.uuid == Self.responseCharCBUUID })
        guard let reqChar, let respChar else {
            completeActiveTransaction(with: "ERR:TorchTube BLE characteristics missing")
            return
        }

        tx.requestChar = reqChar
        tx.responseChar = respChar
        tx.writeType = reqChar.properties.contains(.write) ? .withResponse : .withoutResponse
        activeTransaction = tx

        peripheral.setNotifyValue(true, for: respChar)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let tx = activeTransaction,
              tx.peripheralId == peripheral.identifier,
              characteristic.uuid == Self.responseCharCBUUID else {
            return
        }
        if let error {
            completeActiveTransaction(with: "ERR:\(error.localizedDescription)")
            return
        }
        guard characteristic.isNotifying else {
            completeActiveTransaction(with: "ERR:BLE notification subscription failed")
            return
        }
        sendNextPayloadChunk(on: peripheral)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let tx = activeTransaction,
              tx.peripheralId == peripheral.identifier,
              characteristic.uuid == Self.requestCharCBUUID else {
            return
        }
        if let error {
            completeActiveTransaction(with: "ERR:\(error.localizedDescription)")
            return
        }
        if tx.writeOffset < tx.payload.count {
            sendNextPayloadChunk(on: peripheral)
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard var tx = activeTransaction,
              tx.peripheralId == peripheral.identifier,
              characteristic.uuid == Self.responseCharCBUUID else {
            return
        }
        if let error {
            completeActiveTransaction(with: "ERR:\(error.localizedDescription)")
            return
        }
        guard let chunk = characteristic.value, !chunk.isEmpty else { return }

        tx.responseBuffer.append(chunk)
        if tx.responseBuffer.count > Self.maxBleResponseBytes {
            completeActiveTransaction(with: "ERR:Response too large")
            return
        }

        if let newlineIdx = tx.responseBuffer.firstIndex(of: 0x0A) {
            let lineData = Data(tx.responseBuffer[tx.responseBuffer.startIndex..<newlineIdx])
            let response = (String(data: lineData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            completeActiveTransaction(with: response.isEmpty ? "ERR:Empty response" : response)
        } else {
            activeTransaction = tx
        }
    }
}
