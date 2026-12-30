import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

extension BLEConnectionState {
    var hasActivePeripheral: Bool {
        switch self {
        case .connecting, .connected, .reconnecting: true
        default: false
        }
    }

    var captureStatus: String {
        switch self {
        case .idle: "Ready"
        case .scanning: "Scanning…"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .reconnecting: "Reconnecting…"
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var elapsedHeroSize: CGFloat = 60
    @ScaledMetric(relativeTo: .title) private var telemetryValueSize: CGFloat = 30
    @State private var showingProbe = false
    @State private var showingEndConfirmation = false
    @State private var saving = false
    @State private var pendingRecord: TreadmillSessionRecord?
    @State private var saveError: String?
    @State private var livePulse = false

    private var units: UnitPreference { appStore.preferences.units }
    private var state: BLEConnectionState { captureVM.connectionState }
    private var showLiveTelemetry: Bool { captureVM.isConnected || captureVM.isRecording }

    private var canScan: Bool {
        switch state {
        case .poweredOff, .unauthorized, .unsupported: false
        default: true
        }
    }

    private var showsBottomControlsBar: Bool {
        saving || pendingRecord != nil || (!captureVM.isReplayMode && showLiveTelemetry)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                    if showLiveTelemetry {
                        connectedHeaderBar
                        liveTelemetryView
                    } else {
                        scannerCard
                    }
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.top, RunLabSpacing.sm)
                .padding(.bottom, RunLabSpacing.xxl)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if showsBottomControlsBar {
                    bottomControlsBar
                }
            }
            .navigationTitle("Capture")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button(action: onOpenManualEntry) {
                            Label("Log Manually", systemImage: "pencil.line")
                        }
                        Button {
                            showingProbe = true
                        } label: {
                            Label("BLE Probe", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .disabled(saving || pendingRecord != nil)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More capture options")

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showingProbe) {
                BLEProbeSheet(captureVM: captureVM, units: units)
            }
            .confirmationDialog(
                "End Run?",
                isPresented: $showingEndConfirmation,
                titleVisibility: .visible
            ) {
                Button("End & Save", role: .destructive) {
                    Task {
                        guard let record = await captureVM.stopAndFinalize(), record.captureMode == .ftmsLive else {
                            return
                        }
                        await save(record)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saves this run to RunLab.")
            }
            .onAppear {
                updateIdleTimer()
            }
            .onChange(of: captureVM.isConnected) {
                updateIdleTimer()
                if captureVM.isConnected,
                   !captureVM.isReplayMode,
                   let name = captureVM.connectedDeviceName?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !name.isEmpty,
                   !name.hasPrefix("Demo ·"),
                   name != "FTMS Treadmill",
                   name != "Bluetooth Device",
                   (appStore.preferences.profile.preferredTreadmillLabel ?? "").isEmpty {
                    var profile = appStore.preferences.profile
                    profile.preferredTreadmillLabel = name
                    Task { await appStore.updateProfile(profile) }
                }
            }
            .onChange(of: captureVM.isRecording) {
                updateIdleTimer()
            }
            .onDisappear {
                setIdleTimerDisabled(false)
            }
        }
    }

    // MARK: - Disconnected / Scanner State

    private var scannerCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            rowLayout {
                HStack(spacing: RunLabSpacing.md) {
                    ZStack {
                        Circle()
                            .fill(scannerIconTint.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Image(systemName: scannerSymbolName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(scannerIconTint)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(captureVM.isReplayMode
                             ? captureVM.selectedReplayScenario.displayName
                             : (captureVM.connectedDeviceName ?? "Treadmill"))
                            .font(.headline)
                            .foregroundStyle(.primary)

                        HStack(spacing: RunLabSpacing.xs) {
                            Text(captureVM.isReplayMode ? "Replay" : state.captureStatus)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            if state == .scanning || isConnecting {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                if captureVM.isReplayMode {
                    Button("Stop Replay") {
                        Task { await captureVM.stopReplay() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                } else if state.hasActivePeripheral {
                    Button("Disconnect") {
                        Task { await captureVM.disconnect() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                } else if state == .scanning {
                    Button("Stop Scan") {
                        Task { await captureVM.stopScanning() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                } else if canScan {
                    Button("Scan") {
                        Task { await captureVM.startScanning() }
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                }
            }

            if let btMessage = bluetoothStateMessage {
                Text(btMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if state == .unauthorized {
                    Button("Open Settings", action: openSystemSettings)
                        .buttonStyle(RunLabSecondaryButtonStyle())
                }
            }

            if !captureVM.isReplayMode && !state.hasActivePeripheral && canScan {
                if state == .scanning || !captureVM.discoveredDevices.isEmpty {
                    Divider()

                    if captureVM.discoveredDevices.isEmpty {
                        Text("Searching…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, RunLabSpacing.xs)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(captureVM.discoveredDevices.enumerated()), id: \.element.id) { index, device in
                                discoveredDeviceRow(device)
                                if index < captureVM.discoveredDevices.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    }
                }

                Divider()

                Toggle("Show all devices", isOn: $captureVM.includeAllBluetoothDevices)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .onChange(of: captureVM.includeAllBluetoothDevices) {
                        if state == .scanning {
                            Task { await captureVM.startScanning() }
                        }
                    }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface(elevated: true)
    }

    private func discoveredDeviceRow(_ device: DiscoveredTreadmill) -> some View {
        let signal = SignalStrength(rssi: device.rssi)

        return rowLayout {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text(device.name)
                    .font(.headline)
                    .foregroundStyle(.primary)

                HStack(spacing: RunLabSpacing.sm) {
                    signalBars(for: signal)
                    Text(device.advertisesFTMS ? "\(signal.label) · FTMS" : signal.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Signal \(signal.label)\(device.advertisesFTMS ? ", FTMS treadmill" : "")")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Connect") {
                Task { await captureVM.connect(to: device) }
            }
            .buttonStyle(RunLabSecondaryButtonStyle())
            .accessibilityLabel("Connect to \(device.name)")
        }
        .padding(.vertical, RunLabSpacing.sm)
    }

    // MARK: - Connected / Recording State

    private var connectedHeaderBar: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            rowLayout {
                HStack(spacing: RunLabSpacing.sm) {
                    statusDot

                    VStack(alignment: .leading, spacing: 2) {
                        Text(captureVM.isReplayMode
                             ? captureVM.selectedReplayScenario.displayName
                             : (captureVM.connectedDeviceName ?? "Treadmill"))
                            .font(.headline)
                            .foregroundStyle(.primary)

                        Text(activeStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                if captureVM.isReplayMode {
                    Button("Stop Replay") {
                        Task { await captureVM.stopReplay() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                } else if !captureVM.isRecording {
                    Button("Disconnect") {
                        Task { await captureVM.disconnect() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                }
            }

            if captureVM.isSignalStale {
                Label("Signal paused · Last readings shown", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(RunLabTheme.warning)
            }
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var liveTelemetryView: some View {
        let speed = captureVM.latestSpeedMetersPerSecond
        let incline = captureVM.latestInclinePercent
        let distance = captureVM.cumulativeDistanceMeters
        let isDerivedDistance = distance != nil && captureVM.distanceProvenance == .derived
        let speedText = speed.map { RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units) } ?? "—"
        let paceText = speed.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—"
        let inclineText = incline.map { RunLabFormatting.formatGrade(percent: $0) } ?? "—"
        let distanceText = distance.map { RunLabFormatting.formatDistance(meters: $0, units: units) } ?? "—"

        return VStack(spacing: RunLabSpacing.lg) {
            VStack(spacing: RunLabSpacing.sm) {
                liveStatusPill

                Text(RunLabFormatting.formatDuration(seconds: captureVM.elapsedSeconds))
                    .font(.system(size: elapsedHeroSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, RunLabSpacing.xl)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Elapsed Time, \(liveStatusLabel)")
            .accessibilityValue(RunLabFormatting.formatDuration(seconds: captureVM.elapsedSeconds))

            if typeSize.isAccessibilitySize {
                VStack(spacing: RunLabSpacing.md) {
                    telemetryTile("Speed", speedText, color: RunLabTheme.speed, symbol: "gauge.with.dots.needle.67percent")
                    telemetryTile("Pace", paceText, color: .primary, symbol: "timer")
                    telemetryTile("Incline", inclineText, color: RunLabTheme.incline, symbol: "arrow.up.right")
                    telemetryTile(
                        "Distance",
                        distanceText,
                        color: .primary,
                        symbol: "ruler",
                        caption: isDerivedDistance ? "From speed" : nil
                    )
                }
            } else {
                Grid(horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.md) {
                    GridRow {
                        telemetryTile("Speed", speedText, color: RunLabTheme.speed, symbol: "gauge.with.dots.needle.67percent")
                        telemetryTile("Pace", paceText, color: .primary, symbol: "timer")
                    }
                    GridRow {
                        telemetryTile("Incline", inclineText, color: RunLabTheme.incline, symbol: "arrow.up.right")
                        telemetryTile(
                            "Distance",
                            distanceText,
                            color: .primary,
                            symbol: "ruler",
                            caption: isDerivedDistance ? "From speed" : nil
                        )
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Telemetry")
    }

    private var liveStatusPill: some View {
        let shouldPulse = captureVM.isRecording && !captureVM.isPaused && !captureVM.isSignalStale && !reduceMotion

        return HStack(spacing: 6) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
                .scaleEffect(shouldPulse && livePulse ? 1.3 : 1.0)
                .opacity(shouldPulse && livePulse ? 0.55 : 1.0)
                .animation(
                    shouldPulse ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
                    value: livePulse
                )

            Text(liveStatusLabel)
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(statusDotColor == .secondary ? Color.secondary : statusDotColor)
        }
        .padding(.horizontal, RunLabSpacing.md)
        .padding(.vertical, 5)
        .background(statusDotColor.opacity(0.14), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(statusDotColor.opacity(0.28), lineWidth: 1)
        }
        .onAppear {
            livePulse = shouldPulse
        }
        .onChange(of: shouldPulse) { _, active in
            livePulse = active
        }
    }

    private func telemetryTile(
        _ name: String,
        _ value: String,
        color: Color = .primary,
        symbol: String,
        caption: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color == .primary ? Color.secondary : color)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.system(size: telemetryValueSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(value == "—" ? Color.secondary : color)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.7)

            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .runLabSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(
            value == "—"
                ? "Unavailable"
                : (caption.map { "\(value), \($0)" } ?? value)
        )
    }

    // MARK: - Bottom Controls Bar

    private var bottomControlsBar: some View {
        VStack(spacing: 0) {
            Divider()

            VStack(spacing: RunLabSpacing.sm) {
                if saving {
                    ProgressView("Saving recording…")
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else if let pendingRecord {
                    SyncStatusBanner(
                        tone: .error,
                        message: "Couldn’t save run",
                        detail: saveError,
                        actionTitle: "Retry Save",
                        action: { Task { await save(pendingRecord) } }
                    )
                } else if captureVM.isRecording {
                    if captureVM.isPaused {
                        controlsLayout {
                            Button {
                                captureVM.resumeRecording()
                            } label: {
                                Label("Resume", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabPrimaryButtonStyle())

                            Button(role: .destructive) {
                                showingEndConfirmation = true
                            } label: {
                                Label("End & Save", systemImage: "stop.fill")
                                    .foregroundStyle(RunLabTheme.critical)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                        }
                    } else {
                        controlsLayout {
                            Button {
                                captureVM.pauseRecording()
                            } label: {
                                Label("Pause", systemImage: "pause.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabPrimaryButtonStyle())

                            Button {
                                showingEndConfirmation = true
                            } label: {
                                Label("End", systemImage: "stop.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                        }
                    }
                } else if captureVM.isConnected {
                    Button {
                        captureVM.startRecording()
                    } label: {
                        Label("Start Recording", systemImage: "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(captureVM.isSignalStale)

                    if captureVM.isSignalStale {
                        Text("Signal paused")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Helpers

    private var rowLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: RunLabSpacing.sm))
    }

    private var controlsLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
    }

    private var isConnecting: Bool {
        switch state {
        case .connecting, .reconnecting: true
        default: false
        }
    }

    private var activeStatusText: String {
        if captureVM.isReplayMode {
            return "Replay"
        }
        if captureVM.isRecording {
            return captureVM.isPaused ? "Paused" : "Recording"
        }
        return state.captureStatus
    }

    private var liveStatusLabel: String {
        if captureVM.isSignalStale {
            return "STALE"
        }
        if captureVM.isReplayMode {
            return "REPLAY"
        }
        if captureVM.isRecording {
            return captureVM.isPaused ? "PAUSED" : "LIVE"
        }
        return "READY"
    }

    private var scannerSymbolName: String {
        switch state {
        case .poweredOff, .unauthorized, .unsupported:
            "antenna.radiowaves.left.and.right.slash"
        default:
            "dot.radiowaves.left.and.right"
        }
    }

    private var scannerIconTint: Color {
        switch state {
        case .poweredOff, .unauthorized, .unsupported:
            RunLabTheme.warning
        case .scanning, .connecting, .reconnecting:
            RunLabTheme.tint
        case .connected:
            RunLabTheme.positiveDelta
        default:
            RunLabTheme.speed
        }
    }

    private var statusDot: some View {
        Circle()
            .fill(statusDotColor)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var statusDotColor: Color {
        if captureVM.isSignalStale {
            return RunLabTheme.warning
        }
        if captureVM.isRecording && !captureVM.isPaused {
            return RunLabTheme.critical
        }
        if captureVM.isConnected || captureVM.isReplayMode {
            return RunLabTheme.positiveDelta
        }
        return .secondary
    }

    private var bluetoothStateMessage: String? {
        guard !captureVM.isReplayMode else { return nil }
        switch state {
        case .poweredOff:
            return "Turn on Bluetooth to scan for treadmills."
        case .unauthorized:
            return "Allow Bluetooth access in Settings to find treadmills."
        case .unsupported:
            return "Bluetooth isn’t available on this device."
        case .disconnected(let reason?):
            return reason
        default:
            return nil
        }
    }

    private func signalBars(for strength: SignalStrength) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                let filled = index < strength.filledBars
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(filled ? strength.color : Color.secondary.opacity(0.28))
                    .frame(width: 3, height: CGFloat(5 + index * 3))
            }
        }
        .accessibilityHidden(true)
    }

    private func save(_ record: TreadmillSessionRecord) async {
        guard !saving, record.captureMode == .ftmsLive else { return }
        saving = true
        defer { saving = false }
        pendingRecord = record
        do {
            let saved = try await appStore.saveRecordedTreadmillSession(record, title: "Treadmill Run")
            pendingRecord = nil
            saveError = nil
            onSavedSession(saved.id)
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func updateIdleTimer() {
        setIdleTimerDisabled(captureVM.isConnected || captureVM.isRecording)
    }

    private func setIdleTimerDisabled(_ disabled: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }
}

private enum SignalStrength {
    case strong
    case fair
    case weak

    init(rssi: Int) {
        if rssi >= -60 {
            self = .strong
        } else if rssi >= -75 {
            self = .fair
        } else {
            self = .weak
        }
    }

    var label: String {
        switch self {
        case .strong: "Strong"
        case .fair: "Fair"
        case .weak: "Weak"
        }
    }

    var filledBars: Int {
        switch self {
        case .strong: 3
        case .fair: 2
        case .weak: 1
        }
    }

    var color: Color {
        switch self {
        case .strong: RunLabTheme.positiveDelta
        case .fair: RunLabTheme.warning
        case .weak: .secondary
        }
    }
}
