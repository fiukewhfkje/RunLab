import RunLabCore
import SwiftUI
import CoreBluetooth

struct RecorderModePicker: View {
    @AppStorage("personalMode") private var enabled = true
    @ObservedObject private var recorder = Recorder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Mode")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Picker("Mode", selection: $enabled) {
                Text("Standard").tag(false)
                Text("T6 Recorder").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(recorder.active)
            .accessibilityLabel("RunLab mode")
            .accessibilityHint(recorder.active ? "Finish recording to change modes." : "T6 Recorder shows recording controls on Overview.")
        }
        .padding(.vertical, 6)
    }
}

struct TraceControl: View {
    let units: UnitPreference
    @AppStorage("personalMode") private var enabled = true
    @ObservedObject private var recorder = Recorder.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if enabled {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    control
                    statusLabel.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    control
                    statusLabel
                }
            }
            .onChange(of: phase, initial: true) { _, value in
                if value == .active { recorder.checkTimeout() }
            }
        }
    }
    private var control: some View {
        Button {
            if recorder.active { recorder.stop() } else { recorder.start() }
        } label: {
            Label(recorder.active ? (recorder.hasReadings ? "Finish" : "Cancel") : "Record T6",
                  systemImage: recorder.active ? (recorder.hasReadings ? "stop.circle.fill" : "xmark.circle") : "record.circle")
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .padding(.horizontal, 15)
                .frame(minHeight: 44)
                .background(RunLabTheme.tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(RunLabTheme.tint)
    }

    @ViewBuilder
    private var statusLabel: some View {
        if let status = recorder.status {
            HStack(spacing: 6) {
                if recorder.active && recorder.hasReadings {
                    Circle().fill(RunLabTheme.heartRate).frame(width: 8, height: 8)
                } else if recorder.didSave {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(RunLabTheme.tint)
                }
                if let speed = recorder.beltSpeed, speed > 0 {
                    Text("Recording · \(RunLabFormatting.formatSpeed(metersPerSecond: speed, units: units))")
                        .monospacedDigit()
                } else {
                    Text(status)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

}

enum TraceCoverage: Equatable {
    case complete
    case partial(Int)

    static func best(start: Date, end: Date, traces: [DateInterval]) -> Self? {
        let duration = end.timeIntervalSince(start)
        guard duration > 0, duration.isFinite else { return nil }
        let overlap = traces.reduce(0.0) { best, trace in
            max(best, min(trace.end, end).timeIntervalSince(max(trace.start, start)))
        }
        guard overlap > 0 else { return nil }
        if overlap >= duration * 0.9 { return .complete }
        return .partial(min(89, Int((overlap / duration * 100).rounded())))
    }

    static func best(for session: MatchedRunSession, enabled: Bool, traces: [DateInterval]) -> Self? {
        guard enabled, session.isIndoorFootWorkout, !session.isDemo,
              let watch = session.healthKitWorkout else { return nil }
        return best(start: watch.startDate, end: watch.endDate, traces: traces)
    }

    var symbolName: String {
        switch self {
        case .complete: "checkmark.circle.fill"
        case .partial: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .complete: RunLabTheme.tint
        case .partial: RunLabTheme.warning
        }
    }

    var label: String {
        switch self {
        case .complete: "T6 trace saved"
        case .partial(let percent): "Partial T6 trace · \(percent == 0 ? "<1%" : "\(percent)%")"
        }
    }

    var accessibilityText: String {
        switch self {
        case .complete: "T6 trace saved"
        case .partial(let percent): "Partial T6 trace, \(percent == 0 ? "less than 1%" : "\(percent)%")"
        }
    }
}

struct SavedTraceLabel: View {
    let start: Date
    let end: Date
    @AppStorage("personalMode") private var enabled = true
    @ObservedObject private var recorder = Recorder.shared

    var body: some View {
        if enabled, let coverage = TraceCoverage.best(start: start, end: end, traces: recorder.saved) {
            Label(coverage.label, systemImage: coverage.symbolName)
                .font(.subheadline)
                .foregroundStyle(coverage.tint)
        }
    }
}

struct SavedTraceIcon: View {
    let coverage: TraceCoverage
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        Image(systemName: coverage.symbolName)
            .font(font)
            .foregroundStyle(coverage.tint)
            .fixedSize()
            .accessibilityLabel(coverage.accessibilityText)
    }
}

@MainActor
final class Recorder: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    static let shared = Recorder()
    private static let folder = URL.applicationSupportDirectory.appending(path: "Traces", directoryHint: .isDirectory)
    @Published private(set) var saved = readIntervals()
    @Published private(set) var status: String?

    private static func readIntervals() -> [DateInterval] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        return (files ?? []).compactMap { url in
            guard url.pathExtension == "jsonl", let info = try? url.resourceValues(forKeys: keys),
                  let start = info.creationDate, let end = info.contentModificationDate,
                  end >= start, (info.fileSize ?? 0) > 100 else { return nil }
            return DateInterval(start: start, end: end)
        }
    }
    @Published private(set) var beltSpeed: Double?
    @Published private(set) var hasReadings = false
    @Published private(set) var didSave = false
    @Published private(set) var active = false
    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private let service = CBUUID(string: "1826")
    private let telemetry = CBUUID(string: "2ACD")
    private var file: FileHandle?
    private enum Startup {
        case connecting, waitingForData, waitingForMovement

        var timeoutMessage: String {
            switch self {
            case .connecting: "T6 connection timed out"
            case .waitingForData: "Timed out · no T6 readings"
            case .waitingForMovement: "Timed out · no belt movement detected"
            }
        }
    }
    private var startup = Startup.connecting
    private var deadline = Date.distantPast
    private var timer: Timer?
    private let name = Bundle.main.object(forInfoDictionaryKey: "TreadmillName") as? String

    func start() {
        guard !active, let name, !name.isEmpty else { status = "Configure a T6 first"; return }
        startup = .connecting
        active = true
        hasReadings = false
        didSave = false
        status = "Finding T6…"
        deadline = Date().addingTimeInterval(120)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkTimeout() } }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func checkTimeout() {
        guard active, !hasReadings, Date() >= deadline else { return }
        stop(startup.timeoutMessage)
    }

    func stop(_ message: String? = nil) {
        active = false
        beltSpeed = nil
        timer?.invalidate()
        timer = nil
        central?.stopScan()
        device?.delegate = nil
        if let device { central?.cancelPeripheralConnection(device) }
        device = nil
        central?.delegate = nil
        central = nil
        status = message ?? (hasReadings ? "Trace saved" : "No movement recorded")
        do {
            try file?.close()
            didSave = hasReadings && message == nil
        } catch { status = "Check saved trace" }
        file = nil
        saved = Self.readIntervals()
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
        guard peripheral === device else { return }
        stop(hasReadings ? nil : "Disconnected")
        if didSave { status = "Disconnected · trace saved" }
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
        guard error == nil, characteristic.isNotifying else { stop("Couldn’t subscribe"); return }
        deadline = Date().addingTimeInterval(120)
        startup = .waitingForData
        status = "Start the belt"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic.uuid == telemetry else { return }
        checkTimeout()
        guard active, error == nil, let bytes = characteristic.value else { return }
        guard bytes.count == 28, bytes.starts(with: [0xfe, 0x07]) else { stop("Unexpected T6 format"); return }
        let speed = Double(UInt16(bytes[2]) | (UInt16(bytes[3]) << 8)) / 360
        let moving = speed > 0
        guard moving || file != nil else {
            if startup != .waitingForMovement {
                startup = .waitingForMovement
                status = "Connected · belt stopped"
            }
            return
        }
        do {
            if file == nil {
                var folder = Self.folder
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
                       "timestampISO8601": Date().ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))]
            try file?.write(contentsOf: JSONEncoder().encode(row) + Data([10]))
            if !hasReadings {
                hasReadings = true
                timer?.invalidate()
                timer = nil
            }
            if beltSpeed != speed { beltSpeed = speed }
            let next = moving ? "Recording" : "Belt stopped"
            if status != next { status = next }
        } catch { stop("Save failed · check storage") }
    }
}
