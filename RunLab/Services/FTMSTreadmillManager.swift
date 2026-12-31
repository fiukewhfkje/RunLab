#if canImport(CoreBluetooth)
import CoreBluetooth
import Foundation
import RunLabCore

@MainActor
final class FTMSTreadmillManager: NSObject, TreadmillBLEClientProtocol,
    @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private nonisolated let channel = AsyncStream<BLEClientEvent>.makeStream()
    private lazy var central = CBCentralManager(delegate: self, queue: .main)
    private let service = CBUUID(string: FTMSConstants.serviceUUID)
    private let feature = CBUUID(string: FTMSConstants.featureUUID)
    private let telemetry = CBUUID(string: FTMSConstants.treadmillDataUUID)
    private var scanRequested = false
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var discoveries: [UUID: DiscoveredTreadmill] = [:]
    private var selected: CBPeripheral?
    private var label = "FTMS Treadmill"
    private var features: TreadmillFeatureFlags?
    private var assembler = FTMSSessionAssembler()
    private var idleTask: Task<Void, Never>?
    private var staleTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var isStale = false
    private var connection = FTMSConnectionPolicy()
    private var reconnectTask: Task<Void, Never>?
    private var scanTimeoutTask: Task<Void, Never>?
    private var connectTimeoutTask: Task<Void, Never>?

    deinit {
        idleTask?.cancel()
        scanTimeoutTask?.cancel()
        connectTimeoutTask?.cancel()
        reconnectTask?.cancel()
        staleTask?.cancel()
        flushTask?.cancel()
        channel.continuation.finish()
    }

    nonisolated func events() -> AsyncStream<BLEClientEvent> { channel.stream }

    private func emit(_ event: BLEClientEvent) {
        if case .sampleReceived(let sample) = event, (sample.speedMetersPerSecond ?? 0) > 0 {
            connection.resetIdleDeadline()
        }
        channel.continuation.yield(event)
    }

    func startScanning() {
        guard selected == nil else { return }
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        scanRequested = true
        peripherals.removeAll()
        discoveries.removeAll()
        emit(.discovered([]))
        centralManagerDidUpdateState(central)
    }

    func stopScanning() {
        scanRequested = false
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        if central.isScanning { central.stopScan() }
        peripherals.removeAll()
        discoveries.removeAll()
        emit(.discovered([]))
        if selected == nil && central.state == .poweredOn { emit(.stateChanged(.idle)) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if scanRequested {
                if central.isScanning { central.stopScan() }
                central.scanForPeripherals(withServices: nil)
                emit(.stateChanged(.scanning))
                startScanTimeout()
            } else if selected == nil {
                emit(.stateChanged(.idle))
            }
        case .unknown: break
        default:
            if selected != nil { finish("Bluetooth unavailable") }
            switch central.state {
            case .unauthorized: emit(.stateChanged(.unauthorized))
            case .unsupported: emit(.stateChanged(.unsupported))
            default: emit(.stateChanged(.poweredOff))
            }
        }
    }

    private func startScanTimeout() {
        scanTimeoutTask?.cancel()
        scanTimeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, !Task.isCancelled, self.scanRequested else { return }
            self.scanRequested = false
            self.scanTimeoutTask = nil
            if self.central.isScanning { self.central.stopScan() }
            if self.discoveries.isEmpty {
                self.peripherals.removeAll()
                self.emit(.discovered([]))
                self.emit(.stateChanged(.disconnected(reason: "No treadmill found nearby. Wake the treadmill and try again.")))
            } else {
                self.emit(.stateChanged(.idle))
            }
        }
    }

    static func matchesTreadmillDiscovery(isFTMS: Bool, name: String?) -> Bool {
        if isFTMS { return true }
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let lower = raw.lowercased()
        let brandSubstrings = [
            "treadmill", "bowflex", "jrny", "nautilus", "horizon", "nordictrack",
            "proform", "pro-form", "technogym", "lifefitness", "life fitness",
            "precor", "woodway", "peloton", "landice", "ftms", "schwinn",
            "wahoo", "assault", "startrac", "star trac", "sole f", "sole s",
            "sole tt", "solef", "matrix t", "7.0at", "7.4at", "7.8at"
        ]
        if brandSubstrings.contains(where: { lower.contains($0) }) {
            return true
        }
        let tokens = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let modelTokens: Set<String> = ["t6", "t10", "t22", "t101", "t202", "f63", "f65", "f80", "f85", "tt8", "sole"]
        return !tokens.isDisjoint(with: modelTokens)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanRequested else { return }
        let id = peripheral.identifier
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isFTMS = advertised.contains(service)
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let peripheralName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let realName = [localName, peripheralName].compactMap { $0 }.first { !$0.isEmpty }
        let existing = discoveries[id]
        let combinedFTMS = isFTMS || (existing?.advertisesFTMS ?? false)
        let name = realName ?? existing?.deviceName

        guard Self.matchesTreadmillDiscovery(isFTMS: combinedFTMS, name: name) else {
            return
        }

        peripherals[id] = peripheral
        let rssiValue = RSSI.intValue == 127 ? -100 : RSSI.intValue
        discoveries[id] = .init(
            id: id,
            name: name,
            rssi: rssiValue,
            advertisesFTMS: combinedFTMS
        )
        emit(.discovered(discoveries.values.sorted(by: DiscoveredTreadmill.scanOrder)))
    }

    func connect(to deviceID: UUID) {
        guard selected == nil, central.state == .poweredOn, let device = peripherals[deviceID] else { return }
        let chosenLabel = discoveries[deviceID]?.name ?? "Treadmill"
        scanRequested = false
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        if central.isScanning { central.stopScan() }
        peripherals.removeAll()
        discoveries.removeAll()
        emit(.discovered([]))

        selected = device
        label = chosenLabel
        flushTask?.cancel()
        flushTask = nil
        staleTask?.cancel()
        staleTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        assembler = .init()
        features = nil
        isStale = false
        connection = FTMSConnectionPolicy()
        emit(.stateChanged(.connecting(deviceName: label)))
        startConnection(device)
    }

    private func startConnection(_ device: CBPeripheral) {
        connectTimeoutTask?.cancel()
        connectTimeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, !Task.isCancelled, self.selected === device else { return }
            self.finish("Couldn’t connect to \(self.label). Wake the treadmill and try again.")
        }
        central.connect(device)
    }

    func disconnect() {
        stopScanning()
        finish(nil)
    }

    private func flush() {
        flushTask?.cancel()
        flushTask = nil
        if let sample = assembler.flush() { emit(.sampleReceived(sample)) }
    }

    private func watchIdleConnection() {
        idleTask?.cancel()
        guard let deadline = connection.idleDeadline else { return }
        idleTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled, let current = self.connection.idleDeadline else { return }
            if current <= .now {
                self.finish(nil)
            } else {
                self.watchIdleConnection()
            }
        }
    }

    private func finish(_ reason: String?) {
        idleTask?.cancel()
        idleTask = nil
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        staleTask?.cancel()
        staleTask = nil
        flush()
        let hadSelected = selected != nil
        if reason != nil, hadSelected, !isStale, connection.isSubscribed || assembler.lastDate != nil {
            let staleSince = assembler.lastDate ?? Date()
            isStale = true
            emit(.signalStale(since: staleSince))
        }
        if hadSelected {
            assembler.markDisconnected()
        }
        connection = FTMSConnectionPolicy()
        isStale = false
        peripherals.removeAll()
        discoveries.removeAll()
        emit(.discovered([]))
        if let device = selected {
            selected = nil
            device.delegate = nil
            if central.state == .poweredOn { central.cancelPeripheralConnection(device) }
        }
        emit(.stateChanged(.disconnected(reason: reason)))
    }

    func beginSession() {
        flushTask?.cancel()
        flushTask = nil
        assembler = .init()
        staleTask?.cancel()
        staleTask = nil
        isStale = false
        idleTask?.cancel()
        connection.beginRecording()
    }

    func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord? {
        connection.endRecording()
        watchIdleConnection()
        if reconnectTask != nil || connectTimeoutTask != nil { finish(nil) }
        flush()
        return assembler.finalize(machineLabel: machineLabel ?? label, featureFlags: features, captureMode: .ftmsLive)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === selected else { return }
        peripheral.delegate = self
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        finish("Couldn’t connect to \(label). Wake the treadmill and try again.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        let hadLiveSignal = connection.isSubscribed
        let retry = connection.disconnectAndShouldRetry(receivedData: assembler.lastDate != nil)
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        staleTask?.cancel()
        staleTask = nil
        flush()
        let staleSince = assembler.lastDate ?? Date()
        assembler.markDisconnected()
        if hadLiveSignal && !isStale {
            isStale = true
            emit(.signalStale(since: staleSince))
        }
        guard retry, central.state == .poweredOn else {
            return finish("Connection lost. Scan again when nearby.")
        }
        emit(.stateChanged(.reconnecting(deviceName: label)))
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        reconnectTask = Task { [weak self, weak peripheral] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, let peripheral, !Task.isCancelled, peripheral === self.selected else { return }
            self.reconnectTask = nil
            guard self.connection.isRecording, self.central.state == .poweredOn,
                  peripheral.state == .disconnected, ContinuousClock.now < deadline else {
                return self.finish("Connection lost. Scan again when nearby.")
            }
            self.startConnection(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === selected else { return }
        guard error == nil, let ftms = peripheral.services?.first(where: { $0.uuid == service }) else {
            return finish("\(label) doesn’t support Bluetooth FTMS telemetry.")
        }
        peripheral.discoverCharacteristics([feature, telemetry], for: ftms)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === selected, service.uuid == self.service else { return }
        guard error == nil, let characteristics = service.characteristics,
              let data = characteristics.first(where: { $0.uuid == telemetry }),
              data.properties.contains(.notify) else {
            return finish("Couldn’t read treadmill telemetry from \(label). Try again.")
        }
        guard connection.requestSubscription() else { return }
        if let flags = characteristics.first(where: { $0.uuid == feature && $0.properties.contains(.read) }) {
            peripheral.readValue(for: flags)
        }
        peripheral.setNotifyValue(true, for: data)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === selected, characteristic.uuid == telemetry else { return }
        guard error == nil, characteristic.isNotifying else {
            return finish("Couldn’t start live updates from \(label). Try again.")
        }
        guard !connection.isSubscribed else { return }
        connection.confirmSubscription()
        watchIdleConnection()
        guard connection.isSubscribed else { return }
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        emit(.stateChanged(.connected(deviceName: label)))
    }

    private func watchSignal(since date: Date) {
        staleTask?.cancel()
        staleTask = Task { [weak self, timeout = assembler.staleThresholdSeconds] in
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            guard let self, !Task.isCancelled, self.selected != nil, self.connection.isSubscribed, !self.isStale else { return }
            self.staleTask = nil
            self.isStale = true
            self.emit(.signalStale(since: date))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === selected, characteristic.uuid == telemetry || characteristic.uuid == feature else { return }
        let uuid = characteristic.uuid.uuidString
        guard error == nil, let data = characteristic.value else {
            emit(.diagnosticPacket(.init(characteristicUUID: uuid, rawHex: "", summary: "Read failed",
                                         warning: "No characteristic data")))
            return
        }
        let now = Date()
        let events = assembler.receive(data, characteristicUUID: uuid, receivedAt: now,
                                       monotonicSeconds: ProcessInfo.processInfo.systemUptime)
        if characteristic.uuid == telemetry && assembler.lastDate == now {
            if isStale { emit(.signalResumed(at: now)) }
            isStale = false
            watchSignal(since: now)
            flushTask?.cancel()
            flushTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(FTMSSessionAssembler.mergeWindow)) } catch { return }
                if !Task.isCancelled { self?.flush() }
            }
        }
        for event in events {
            if case .featureFlagsRead(let flags) = event { features = flags }
            emit(event)
        }
    }
}
#endif
