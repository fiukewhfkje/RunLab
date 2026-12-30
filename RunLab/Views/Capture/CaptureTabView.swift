import RunLabCore
import SwiftUI

extension BLEConnectionState {
    var hasActivePeripheral: Bool {
        switch self {
        case .connecting, .connected, .reconnecting: true
        default: false
        }
    }

    var captureStatus: String {
        switch self {
        case .idle: "Idle"
        case .scanning: "Scanning"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .reconnecting: "Reconnecting"
        case .poweredOff: "Bluetooth Off"
        case .unauthorized: "Permission Needed"
        case .unsupported: "Bluetooth Unavailable"
        case .disconnected: "Disconnected"
        }
    }
}

struct CaptureTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Bindable var captureVM: TreadmillCaptureViewModel
    let onSavedSession: (UUID) -> Void
    let onOpenManualEntry: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingProbe = false
    @State private var saving = false
    @State private var pendingRecord: TreadmillSessionRecord?
    @State private var saveError: String?

    private var units: UnitPreference { appStore.preferences.units }
    private var state: BLEConnectionState { captureVM.connectionState }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    DemoModeBanner(isDemoModeEnabled: appStore.isDemoMode) {
                        Task { await appStore.toggleDemoMode(false) }
                    }
                    Label("Read-only FTMS (0x1826 / 0x2ACD) — subscribes to telemetry only; never controls belt speed or incline.",
                          systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if captureVM.isReplayMode {
                        SyncStatusBanner(tone: .warning, message: "Synthetic Replay — Isolated from Real Sessions",
                                         detail: captureVM.selectedReplayScenario.displayName,
                                         actionTitle: "Stop Replay", action: { Task { await captureVM.stopReplay() } })
                    }
                    connectionPanel
                    if captureVM.isSignalStale {
                        SyncStatusBanner(tone: .warning, message: "Signal Stale",
                                         detail: "Readings show the last received values.")
                    }
                    telemetry
                    recordingControls
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("Manual console entry").font(.headline)
                        Text("Log distance and incline from the console without Bluetooth.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Log Manually", action: onOpenManualEntry)
                            .buttonStyle(RunLabSecondaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RunLabSpacing.lg)
                    .runLabSurface()
                }
                .padding(RunLabSpacing.lg)
            }
            .background(RunLabTheme.canvasBackground)
            .navigationTitle("Capture")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("BLE Probe", systemImage: "antenna.radiowaves.left.and.right") { showingProbe = true }
                        .disabled(saving || pendingRecord != nil)
                    Button("Manual Log", systemImage: "square.and.pencil", action: onOpenManualEntry)
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
            .sheet(isPresented: $showingProbe) {
                BLEProbeSheet(captureVM: captureVM, units: units)
            }
        }
    }

    private var connectionPanel: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(state.hasActivePeripheral ? captureVM.connectedDeviceName ?? "Treadmill" : "Bluetooth")
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Text(captureVM.isSignalStale ? "Signal Stale" : state.captureStatus)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, RunLabSpacing.md).padding(.vertical, RunLabSpacing.xs)
                    .background(RunLabTheme.surfaceElevated, in: Capsule())
                    .accessibilityLabel("Connection")
                    .accessibilityValue(captureVM.isSignalStale ? "Signal Stale" : state.captureStatus)
            }
            if !captureVM.isReplayMode {
                if case .disconnected(let reason?) = state {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                if state.hasActivePeripheral {
                    if !captureVM.isRecording {
                        Button("Disconnect") { Task { await captureVM.disconnect() } }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                    }
                } else if !captureVM.isRecording {
                    discovery
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .runLabSurface()
    }

    @ViewBuilder private var discovery: some View {
        Toggle("Include non-FTMS advertisements", isOn: $captureVM.includeAllBluetoothDevices)
            .frame(minHeight: 44)
            .onChange(of: captureVM.includeAllBluetoothDevices) {
                if state == .scanning { Task { await captureVM.startScanning() } }
            }
        Text("Some BowFlex treadmills omit 0x1826 from advertisements and reveal FTMS only after connecting.")
            .font(.footnote).foregroundStyle(.secondary)
        if state == .scanning {
            Button("Stop Scan") { Task { await captureVM.stopScanning() } }
                .buttonStyle(RunLabSecondaryButtonStyle())
        } else {
            Button("Scan") { Task { await captureVM.startScanning() } }
                .buttonStyle(RunLabPrimaryButtonStyle())
        }
        ForEach(captureVM.discoveredDevices) { device in
            Divider()
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(device.name).font(.headline)
                    Label("\(device.rssi) dBm", systemImage: "cellularbars")
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityLabel("Signal strength, \(device.rssi) decibel milliwatts")
                    if device.advertisesFTMS {
                        Text("FTMS").font(.caption.bold()).padding(.horizontal, RunLabSpacing.sm)
                            .background(RunLabTheme.tint.opacity(0.15), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Connect") { Task { await captureVM.connect(to: device) } }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                    .accessibilityLabel("Connect to \(device.name)")
            }
        }
    }

    private var telemetry: some View {
        let visible = captureVM.isConnected || captureVM.isRecording
        let speed = visible ? captureVM.latestSpeedMetersPerSecond : nil
        let incline = visible ? captureVM.latestInclinePercent : nil
        let distance = visible ? captureVM.cumulativeDistanceMeters : nil
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .top))
        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            layout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    reading("Speed", speed.map { RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units) } ?? "—", color: RunLabTheme.speed)
                    provenanceCue(speed != nil ? .treadmillMeasured : nil)
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    reading("Pace", speed.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—")
                    provenanceCue(speed != nil ? .derived : nil)
                }
            }
            Divider()
            layout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    reading("Incline", incline.map { RunLabFormatting.formatGrade(percent: $0) } ?? "Not reported", color: RunLabTheme.incline)
                    if incline != nil {
                        ProvenanceBadge(provenance: .treadmillMeasured, compact: true)
                    }
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    reading("Distance", distance.map { RunLabFormatting.formatDistance(meters: $0, units: units) } ?? "—")
                    if distance != nil {
                        ProvenanceBadge(provenance: captureVM.distanceProvenance, compact: true)
                        if captureVM.distanceProvenance == .derived {
                            Text("From speed").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        provenanceCue(nil)
                    }
                }
            }
            Divider()
            layout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    reading("Elapsed time", RunLabFormatting.formatDuration(seconds: visible ? captureVM.elapsedSeconds : 0))
                    provenanceCue(visible ? .derived : nil)
                }
                reading("Packets", visible ? captureVM.packetCount.formatted() : "0")
            }
        }
        .padding(RunLabSpacing.lg)
        .runLabSurface()
    }

    @ViewBuilder
    private func provenanceCue(_ provenance: MeasurementProvenance?) -> some View {
        if let provenance {
            ProvenanceBadge(provenance: provenance, compact: true)
        } else {
            Text("Not reported")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private func reading(_ name: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(value == "Not reported" ? .body : .title2.bold())
                .monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value == "—" ? "Unavailable" : value)
    }

    @ViewBuilder private var recordingControls: some View {
        if saving {
            ProgressView("Saving recording…")
        } else if let pendingRecord {
            SyncStatusBanner(tone: .error, message: "Recording hasn’t been saved", detail: saveError,
                             actionTitle: "Retry Save", action: { Task { await save(pendingRecord) } })
        } else if !captureVM.isReplayMode {
            if captureVM.isRecording {
                Button(captureVM.isPaused ? "Resume" : "Pause") {
                    if captureVM.isPaused { captureVM.resumeRecording() } else { captureVM.pauseRecording() }
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
                Button("Stop & Save") {
                    Task {
                        guard let record = await captureVM.stopAndFinalize(), record.captureMode == .ftmsLive else { return }
                        await save(record)
                    }
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            } else if captureVM.isConnected {
                Button("Start Recording") { captureVM.startRecording() }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(appStore.isDemoMode || captureVM.isSignalStale)
                if appStore.isDemoMode {
                    Text("Exit Demo Mode to record a real session.").font(.footnote)
                }
            }
        }
    }

    private func save(_ record: TreadmillSessionRecord) async {
        guard !saving, record.captureMode == .ftmsLive else { return }
        saving = true
        defer { saving = false }
        pendingRecord = record
        guard !appStore.isDemoMode else {
            saveError = "Exit Demo Mode and retry to save this real session."
            return
        }
        do {
            let saved = try await appStore.saveRecordedTreadmillSession(record, title: "Treadmill Run")
            pendingRecord = nil
            saveError = nil
            onSavedSession(saved.id)
        } catch {
            saveError = error.localizedDescription
        }
    }
}
