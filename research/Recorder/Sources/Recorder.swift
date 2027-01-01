import SwiftUI
import CoreBluetooth

@main
struct TraceApp: App {
    @StateObject private var recorder = Recorder()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 22) {
                Label("RunLab Trace", systemImage: "waveform.path.ecg")
                    .font(.headline).foregroundStyle(.secondary)
                Spacer()
                Text(recorder.status).font(.largeTitle.bold())
                Text("\(recorder.count) readings saved")
                    .font(.title3.monospacedDigit())
                Text("Start before the belt moves. Each run saves separately on this iPhone. Recording ends on disconnect or after 90 seconds without movement.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    if recorder.active { recorder.stop() } else { recorder.start() }
                } label: {
                    Label(recorder.active ? "Finish" : "Record T6", systemImage: recorder.active ? "stop.fill" : "record.circle")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.78, green: 1, blue: 0.18))
                .foregroundStyle(.black)
            }
            .padding(28)
            .preferredColorScheme(.dark)
            .onChange(of: phase) { _, value in
                if value == .active { recorder.checkTimeout() }
            }
        }
    }
}

final class Recorder: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Ready"
    @Published private(set) var count = 0
    @Published private(set) var active = false
    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private let service = CBUUID(string: "1826")
    private let telemetry = CBUUID(string: "2ACD")
    private var file: FileHandle?
    private var deadline = Date.distantPast
    private var timer: Timer?
    private let name = Bundle.main.object(forInfoDictionaryKey: "TreadmillName") as? String

    func start() {
        guard !active, let name, !name.isEmpty else { status = "Configure a T6 first"; return }
        active = true
        count = 0
        status = "Finding T6…"
        deadline = Date().addingTimeInterval(120)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.checkTimeout() }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func checkTimeout() {
        if active && Date() >= deadline { stop() }
    }

    func stop(_ message: String? = nil) {
        active = false
        timer?.invalidate()
        timer = nil
        central?.stopScan()
        device?.delegate = nil
        if let device { central?.cancelPeripheralConnection(device) }
        device = nil
        central?.delegate = nil
        central = nil
        status = message ?? (count > 0 ? "Saved" : "No movement recorded")
        do { try file?.close() } catch { status = "Check saved trace" }
        file = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        switch central.state {
        case .poweredOn: central.scanForPeripherals(withServices: nil)
        case .unknown, .resetting: break
        default: stop("Check Bluetooth access")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, device == nil,
              (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name) == name else { return }
        central.stopScan()
        device = peripheral
        peripheral.delegate = self
        status = "Connecting…"
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if peripheral === device { peripheral.discoverServices([service]) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { stop("Couldn’t connect") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { stop(count > 0 ? "Disconnected · trace saved" : "Disconnected") }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device else { return }
        guard let match = peripheral.services?.first(where: { $0.uuid == service }) else { stop("T6 service missing"); return }
        peripheral.discoverCharacteristics([telemetry], for: match)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device else { return }
        guard let data = service.characteristics?.first(where: { $0.uuid == telemetry && $0.properties.contains(.notify) }) else {
            stop("T6 readings unavailable")
            return
        }
        peripheral.setNotifyValue(true, for: data)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device else { return }
        guard characteristic.isNotifying else { stop("Couldn’t subscribe"); return }
        status = "Start the belt"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic.uuid == telemetry else { return }
        checkTimeout()
        guard active, error == nil, let bytes = characteristic.value else { return }
        guard bytes.count == 28, bytes.starts(with: [0xfe, 0x07]) else { stop("Unexpected T6 format"); return }
        let moving = bytes[2] != 0 || bytes[3] != 0
        guard moving || file != nil else { return }
        if moving { deadline = Date().addingTimeInterval(90) }
        do {
            if file == nil {
                var folder = URL.applicationSupportDirectory.appending(path: "Traces", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                let url = folder.appending(path: UUID().uuidString + ".jsonl")
                let header = Data("{\"schema\":\"runlab_ble_probe_v1\",\"isReplay\":false}\n".utf8)
                try header.write(to: url, options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication])
                file = try FileHandle(forWritingTo: url)
                try file?.seekToEnd()
            }
            let row = ["characteristicUUID": "2ACD", "rawHex": bytes.map { String(format: "%02X", $0) }.joined(separator: " "),
                       "timestampISO8601": Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))]
            try file?.write(contentsOf: JSONEncoder().encode(row) + Data([10]))
            count += 1
            status = moving ? "Recording" : "Belt stopped"
        } catch { stop("Save failed · check storage") }
    }
}
