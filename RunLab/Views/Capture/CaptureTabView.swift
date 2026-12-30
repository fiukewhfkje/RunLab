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
                    connectionPanel
                    telemetry
                    recordingControls
                    if !state.hasActivePeripheral && state != .scanning && !captureVM.isRecording
                        && !captureVM.isReplayMode && pendingRecord == nil {
                        Button("Or log manually", action: onOpenManualEntry)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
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

    private var rowLayout: AnyLayout {
        typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    }

    private var connectionPanel: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            rowLayout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(captureVM.isReplayMode ? captureVM.selectedReplayScenario.displayName
                         : captureVM.connectedDeviceName ?? "Treadmill")
                        .font(.headline)
                    HStack(spacing: RunLabSpacing.xs) {
                        Circle()
                            .fill(captureVM.isSignalStale ? RunLabTheme.warning :
                                    captureVM.isConnected ? RunLabTheme.positiveDelta : Color.secondary)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(captureVM.isReplayMode ? "Synthetic Replay" : state.captureStatus)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if captureVM.isReplayMode {
                    Button("Stop Replay") { Task { await captureVM.stopReplay() } }
                        .buttonStyle(.bordered)
                } else if !captureVM.isRecording {
                    if state.hasActivePeripheral {
                        Button("Disconnect") { Task { await captureVM.disconnect() } }
                            .buttonStyle(.bordered)
                    } else if state == .scanning {
                        Button("Stop Scan") { Task { await captureVM.stopScanning() } }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Scan") { Task { await captureVM.startScanning() } }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(RunLabTheme.onTint)
                            .tint(RunLabTheme.tint)
                    }
                }
            }
            .controlSize(.large)
            if captureVM.isSignalStale {
                Label("Stale signal · Last readings", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(RunLabTheme.warning)
            }
            if !captureVM.isReplayMode {
                if case .disconnected(let reason?) = state {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                if !state.hasActivePeripheral && !captureVM.isRecording {
                    discovery
                }
            }
        }
        .padding(RunLabSpacing.md)
        .runLabSurface()
    }

    @ViewBuilder private var discovery: some View {
        Toggle("Include all Bluetooth devices", isOn: $captureVM.includeAllBluetoothDevices)
            .font(.subheadline)
            .frame(minHeight: 44)
            .onChange(of: captureVM.includeAllBluetoothDevices) {
                if state == .scanning { Task { await captureVM.startScanning() } }
            }
        ForEach(captureVM.discoveredDevices) { device in
            Divider()
            rowLayout {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(device.name).font(.headline)
                    Text("\(device.rssi) dBm\(device.advertisesFTMS ? " · FTMS" : "")")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("Signal strength, \(device.rssi) decibel milliwatts\(device.advertisesFTMS ? ", FTMS" : "")")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Connect") { Task { await captureVM.connect(to: device) } }
                    .buttonStyle(.bordered).controlSize(.large)
                    .accessibilityLabel("Connect to \(device.name)")
            }
        }
    }

    private var telemetry: some View {
        let visible = captureVM.isConnected || captureVM.isRecording
        let speed = visible ? captureVM.latestSpeedMetersPerSecond : nil
        let incline = visible ? captureVM.latestInclinePercent : nil
        let distance = visible ? captureVM.cumulativeDistanceMeters : nil
        let columns = Array(repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .topLeading),
                            count: typeSize >= .xxLarge ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: RunLabSpacing.xl) {
            reading("Speed", speed.map { RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units) } ?? "—", color: RunLabTheme.speed)
            reading("Pace", speed.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—")
            reading("Incline", incline.map { RunLabFormatting.formatGrade(percent: $0) } ?? "—", color: RunLabTheme.incline)
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                reading("Distance", distance.map { RunLabFormatting.formatDistance(meters: $0, units: units) } ?? "—")
                if distance != nil && captureVM.distanceProvenance == .derived {
                    Text("From speed").font(.caption).foregroundStyle(.secondary)
                }
            }
            reading("Time", visible ? RunLabFormatting.formatDuration(seconds: captureVM.elapsedSeconds) : "—")
            reading("Packets", visible ? captureVM.packetCount.formatted() : "—")
        }
        .padding(RunLabSpacing.lg)
        .runLabSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Telemetry")
    }

    private func reading(_ name: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title.bold().monospacedDigit())
                .foregroundStyle(value == "—" ? Color.secondary : color)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)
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
                Button {
                    if captureVM.isPaused { captureVM.resumeRecording() } else { captureVM.pauseRecording() }
                } label: {
                    Label(captureVM.isPaused ? "Resume" : "Pause", systemImage: captureVM.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
                Button {
                    Task {
                        guard let record = await captureVM.stopAndFinalize(), record.captureMode == .ftmsLive else { return }
                        await save(record)
                    }
                } label: {
                    Label("Stop & Save", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            } else if captureVM.isConnected {
                Button {
                    captureVM.startRecording()
                } label: {
                    Label("Start Recording", systemImage: "record.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .disabled(appStore.isDemoMode || captureVM.isSignalStale)
                if appStore.isDemoMode {
                    Text("Exit Demo Mode to record.").font(.footnote)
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
