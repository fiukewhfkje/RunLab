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
    private var scanAll: Bool?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var discoveries: [UUID: DiscoveredTreadmill] = [:]
    private var selected: CBPeripheral?
    private var label = "FTMS Treadmill"
    private var features: TreadmillFeatureFlags?
    private var assembler = FTMSSessionAssembler()
    private var staleTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var isStale = false
    private var reconnectTask: Task<Void, Never>?

    deinit {
        reconnectTask?.cancel()
        staleTask?.cancel()
        flushTask?.cancel()
        channel.continuation.finish()
    }

    nonisolated func events() -> AsyncStream<BLEClientEvent> { channel.stream }

    private func emit(_ event: BLEClientEvent) {
        channel.continuation.yield(event)
    }

    func startScanning(includeAllDevices: Bool = false) {
        guard selected == nil else { return }
        scanAll = includeAllDevices
        peripherals.removeAll()
        discoveries.removeAll()
        emit(.discovered([]))
        centralManagerDidUpdateState(central)
    }

    func stopScanning() {
        scanAll = nil
        if central.isScanning { central.stopScan() }
        if selected == nil && central.state == .poweredOn { emit(.stateChanged(.idle)) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if let scanAll {
                if central.isScanning { central.stopScan() }
                central.scanForPeripherals(withServices: scanAll ? nil : [service])
                emit(.stateChanged(.scanning))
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

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let scanAll else { return }
        let id = peripheral.identifier
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isFTMS = advertised.contains(service)
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let peripheralName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let realName = [localName, peripheralName].compactMap { $0 }.first { !$0.isEmpty }

        if scanAll && !isFTMS && realName == nil && discoveries[id] == nil {
            return
        }

        peripherals[id] = peripheral
        let existing = discoveries[id]
        let name = realName ?? existing?.name ?? (isFTMS ? "FTMS Treadmill" : "Bluetooth Device")
        let rssiValue = RSSI.intValue == 127 ? -100 : RSSI.intValue
        discoveries[id] = .init(
            id: id,
            name: name,
            rssi: rssiValue,
            advertisesFTMS: isFTMS || (existing?.advertisesFTMS ?? false)
        )
        emit(.discovered(discoveries.values.sorted { lhs, rhs in
            if lhs.advertisesFTMS != rhs.advertisesFTMS {
                return lhs.advertisesFTMS
            }
            return lhs.rssi > rhs.rssi
        }))
    }

    func connect(to deviceID: UUID) {
        guard selected == nil, central.state == .poweredOn, let device = peripherals[deviceID] else { return }
        stopScanning()
        selected = device
        label = discoveries[deviceID]?.name ?? "FTMS Treadmill"
        assembler = .init()
        features = nil
        isStale = false
        emit(.stateChanged(.connecting(deviceName: label)))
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

    private func finish(_ reason: String?) {
        reconnectTask?.cancel()
        reconnectTask = nil
        staleTask?.cancel()
        staleTask = nil
        flush()
        if let device = selected {
            selected = nil
            device.delegate = nil
            if central.state == .poweredOn { central.cancelPeripheralConnection(device) }
        }
        emit(.stateChanged(.disconnected(reason: reason)))
    }

    func beginSession() {
        flushTask?.cancel()
        assembler = .init()
    }

    func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord? {
        flush()
        return assembler.finalize(machineLabel: machineLabel ?? label, featureFlags: features, captureMode: .ftmsLive)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === selected else { return }
        peripheral.delegate = self
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === selected { finish("Connection failed") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        staleTask?.cancel()
        staleTask = nil
        flush()
        guard central.state == .poweredOn, reconnectTask == nil else { return finish("Connection lost") }
        reconnectTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finish("Connection lost")
        }
        emit(.stateChanged(.reconnecting(deviceName: label)))
        central.connect(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === selected else { return }
        guard error == nil, let ftms = peripheral.services?.first(where: { $0.uuid == service }) else {
            return finish("Fitness Machine Service unavailable")
        }
        peripheral.discoverCharacteristics([feature, telemetry], for: ftms)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === selected, service.uuid == self.service else { return }
        guard error == nil, let characteristics = service.characteristics,
              let data = characteristics.first(where: { $0.uuid == telemetry }),
              data.properties.contains(.notify) else { return finish("Treadmill notifications unavailable") }
        if let flags = characteristics.first(where: { $0.uuid == feature && $0.properties.contains(.read) }) {
            peripheral.readValue(for: flags)
        }
        peripheral.setNotifyValue(true, for: data)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === selected, characteristic.uuid == telemetry else { return }
        guard error == nil, characteristic.isNotifying else { return finish("Subscription failed") }
        reconnectTask?.cancel()
        reconnectTask = nil
        emit(.stateChanged(.connected(deviceName: label)))
        if staleTask == nil { watchSignal(since: Date()) }
    }

    private func watchSignal(since date: Date) {
        staleTask?.cancel()
        staleTask = Task { [weak self, timeout = assembler.staleThresholdSeconds] in
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            guard let self, !Task.isCancelled else { return }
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
