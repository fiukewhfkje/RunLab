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
        case .idle: "Not Connected"
        case .scanning: "Scanning for treadmills…"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .reconnecting: "Reconnecting…"
        case .poweredOff: "Bluetooth Off"
        case .unauthorized: "Permission Needed"
        case .unsupported: "Bluetooth Unavailable"
        case .disconnected(let reason): reason == nil ? "Not Connected" : "Couldn’t Connect"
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
    @State private var showingDiagnostics = false
    @State private var showingEndConfirmation = false
    @State private var saving = false
    @State private var navigatingAfterSave = false
    @State private var frozenElapsedSeconds: TimeInterval?
    @State private var clearSavedStateTask: Task<Void, Never>?
    @State private var activity = WorkoutActivity.running
    @State private var pendingRecord: TreadmillSessionRecord?
    @State private var saveError: String?
    @State private var livePulse = false
    @State private var scanPulse = false

    private var units: UnitPreference { appStore.preferences.units }
    private var state: BLEConnectionState { captureVM.connectionState }
    private var showLiveTelemetry: Bool { captureVM.isConnected || captureVM.isRecording }

    private var canScan: Bool {
        switch state {
        case .poweredOff, .unauthorized, .unsupported: false
        default: true
        }
    }

    private var isFinishingSave: Bool {
        saving || navigatingAfterSave || pendingRecord != nil
    }

    private var showsBottomControlsBar: Bool {
        isFinishingSave || (!captureVM.isReplayMode && showLiveTelemetry)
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
                        manualEntryCard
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
            .navigationTitle("Treadmill")
            #if os(iOS)
            .navigationBarTitleDisplayMode(showLiveTelemetry ? .inline : .large)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button(action: onOpenManualEntry) {
                            Label("Log Workout", systemImage: "pencil.line")
                        }
                        #if DEBUG
                        Button {
                            showingDiagnostics = true
                        } label: {
                            Label("BLE Diagnostics", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .disabled(isFinishingSave)
                        #endif
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More treadmill options")

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            #if DEBUG
            .sheet(isPresented: $showingDiagnostics) {
                BLEProbeSheet(captureVM: captureVM, units: units)
            }
            #endif
            .confirmationDialog(
                "End Workout?",
                isPresented: $showingEndConfirmation,
                titleVisibility: .visible
            ) {
                Button("End & Save") {
                    Task { await endAndSave() }
                }
                Button("Discard Workout", role: .destructive) {
                    Task { _ = await captureVM.stopAndFinalize() }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                updateIdleTimer()
            }
            .onChange(of: captureVM.isConnected) {
                updateIdleTimer()
                if !captureVM.isConnected {
                    clearSavedState()
                }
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
                if captureVM.isRecording {
                    clearSavedState()
                }
            }
            .onDisappear {
                setIdleTimerDisabled(false)
                clearSavedState()
            }
        }
    }

    // MARK: - Disconnected / Scanner State

    private var scannerCard: some View {
        let shouldPulse = state == .scanning && !reduceMotion

        return VStack(spacing: RunLabSpacing.lg) {
            VStack(spacing: RunLabSpacing.md) {
                ZStack {
                    Circle()
                        .fill(scannerIconTint.opacity(0.08))
                        .frame(width: 72, height: 72)
                        .scaleEffect(shouldPulse && scanPulse ? 1.12 : 1.0)
                        .opacity(shouldPulse && scanPulse ? 0.5 : 1.0)
                        .animation(
                            shouldPulse ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default,
                            value: scanPulse
                        )

                    Circle()
                        .fill(scannerIconTint.opacity(0.16))
                        .frame(width: 48, height: 48)

                    Image(systemName: scannerSymbolName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(scannerIconTint)
                }
                .accessibilityHidden(true)
                .onAppear {
                    scanPulse = shouldPulse
                }
                .onChange(of: shouldPulse) { _, active in
                    scanPulse = active
                }

                VStack(spacing: RunLabSpacing.xs) {
                    Text(scannerTitle)
                        .font(.title3.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)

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
                .accessibilityElement(children: .combine)
            }
            .padding(.top, RunLabSpacing.xs)

            if captureVM.isReplayMode {
                Button {
                    Task { await captureVM.stopReplay() }
                } label: {
                    Text("Stop Replay")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
            } else if state.hasActivePeripheral {
                Button {
                    Task { await captureVM.disconnect() }
                } label: {
                    Text("Disconnect")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
            } else if state == .scanning {
                Button {
                    Task { await captureVM.stopScanning() }
                } label: {
                    Text("Stop Scan")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
            } else if canScan {
                Button {
                    Task {
                        await captureVM.startScanning(
                            preferredDeviceName: appStore.preferences.profile.preferredTreadmillLabel,
                            autoConnect: true
                        )
                    }
                } label: {
                    Text(isDisconnectedWithError ? "Try Again" : "Scan for Treadmill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            }

            if let btMessage = bluetoothStateMessage {
                Label(btMessage, systemImage: isDisconnectedWithError ? "exclamationmark.triangle" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(isDisconnectedWithError ? RunLabTheme.warning : .secondary)
                    .multilineTextAlignment(.center)

                if state == .unauthorized {
                    Button(action: openSystemSettings) {
                        Text("Open Settings")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                }
            }

            if !captureVM.isReplayMode && !state.hasActivePeripheral && canScan
                && !captureVM.discoveredDevices.isEmpty {
                Divider()
                VStack(spacing: RunLabSpacing.xs) {
                    HStack {
                        Text("Nearby Treadmills")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if state != .scanning {
                            Button("Clear") {
                                captureVM.clearDiscoveredDevices()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.tint)
                            .frame(minWidth: 44, minHeight: 44)
                            .padding(.vertical, -6)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                        }
                    }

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
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity)
        .runLabSurface(elevated: true)
    }

    private var manualEntryCard: some View {
        Button(action: onOpenManualEntry) {
            HStack(spacing: RunLabSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RunLabTheme.surfaceInset)
                        .frame(width: 36, height: 36)
                    Image(systemName: "pencil.line")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Log Workout")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("No Bluetooth treadmill?")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .runLabSurface()
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens manual run entry.")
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
                .accessibilityLabel("Signal \(signal.label)\(device.advertisesFTMS ? ", FTMS" : "")")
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

                        Text(state.captureStatus)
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
                } else if !captureVM.isRecording && !isFinishingSave {
                    Button("Disconnect") {
                        Task { await captureVM.disconnect() }
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                }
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
                    .accessibilityHidden(true)

                TimelineView(.animation(minimumInterval: 0.25, paused: !shouldTickElapsedTimer)) { context in
                    let displayedSeconds = isFinishingSave
                        ? (frozenElapsedSeconds ?? captureVM.displayElapsedSeconds(at: context.date))
                        : captureVM.displayElapsedSeconds(at: context.date)
                    let elapsedText = RunLabFormatting.formatWorkoutTime(displayedSeconds)

                    Text(elapsedText)
                        .font(.system(size: elapsedHeroSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.65)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Elapsed Time, \(liveStatusLabel)")
                        .accessibilityValue(elapsedText)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, RunLabSpacing.sm)

            if typeSize >= .xxLarge {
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
        let shouldPulse = captureVM.isRecording && !captureVM.isPaused && !showsSignalWarning && !isFinishingSave && !reduceMotion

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
                    ProgressView("Saving workout…")
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else if navigatingAfterSave {
                    Label("Workout saved", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else if let pendingRecord {
                    SyncStatusBanner(
                        tone: .error,
                        message: "Couldn’t save workout",
                        detail: saveError,
                        actionTitle: "Retry Save",
                        action: { Task { await save(pendingRecord) } }
                    )
                } else if captureVM.isRecording {
                    if isPostDataSilence {
                        Text("If you stopped the treadmill, tap End to save. Otherwise, recording resumes with the next reading.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    controlsLayout {
                        Button {
                            if captureVM.isPaused {
                                captureVM.resumeRecording()
                            } else {
                                captureVM.pauseRecording()
                            }
                        } label: {
                            Label(captureVM.isPaused ? "Resume" : "Pause",
                                  systemImage: captureVM.isPaused ? "play.fill" : "pause.fill")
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
                } else if captureVM.isConnected {
                    TreadmillActivityPicker(activity: $activity)
                    Button {
                        captureVM.startRecording()
                    } label: {
                        Label("Start Recording", systemImage: "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
        }
        .background(RunLabTheme.canvasBackground)
    }

    // MARK: - Helpers

    private var rowLayout: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: RunLabSpacing.sm))
    }

    private var controlsLayout: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
    }

    private var isConnecting: Bool {
        switch state {
        case .connecting, .reconnecting: true
        default: false
        }
    }

    private var isDisconnectedWithError: Bool {
        if case .disconnected(let reason) = state, reason != nil {
            return true
        }
        return false
    }

    private var isLiveConnectionLost: Bool {
        !captureVM.isReplayMode && captureVM.isRecording && !captureVM.isConnected
    }

    private var isWaitingForInitialData: Bool {
        captureVM.isRecording && !captureVM.isReplayMode && !captureVM.isPaused
            && !isLiveConnectionLost && captureVM.recordedSampleCount == 0
    }

    private var isPostDataSilence: Bool {
        captureVM.isRecording && !captureVM.isReplayMode && !captureVM.isPaused
            && !isLiveConnectionLost && captureVM.recordedSampleCount > 0 && captureVM.isSignalStale
    }

    private var showsSignalWarning: Bool {
        isWaitingForInitialData || isPostDataSilence || isLiveConnectionLost
    }

    private var shouldTickElapsedTimer: Bool {
        captureVM.isRecording && captureVM.recordedSampleCount > 0 && !captureVM.isPaused && !captureVM.isSignalStale
            && !isLiveConnectionLost && !isFinishingSave
    }

    private var liveStatusLabel: String {
        if saving { return "SAVING" }
        if navigatingAfterSave { return "SAVED" }
        if pendingRecord != nil { return "UNSAVED" }
        if isLiveConnectionLost {
            if case .reconnecting = state { return "RECONNECTING" }
            return "OFFLINE"
        }
        if isPostDataSilence { return "LAST READING" }
        if isWaitingForInitialData { return "WAITING" }
        if captureVM.isReplayMode {
            return "REPLAY"
        }
        if captureVM.isRecording {
            return captureVM.isPaused ? "PAUSED" : "LIVE"
        }
        return "READY"
    }

    private var scannerTitle: String {
        if captureVM.isReplayMode {
            return captureVM.selectedReplayScenario.displayName
        }
        if let connected = captureVM.connectedDeviceName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !connected.isEmpty {
            return connected
        }
        if let preferred = appStore.preferences.profile.preferredTreadmillLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preferred.isEmpty {
            return preferred
        }
        return "Connect Treadmill"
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
        default:
            RunLabTheme.tint
        }
    }

    private var statusDot: some View {
        Circle()
            .fill(statusDotColor)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var statusDotColor: Color {
        if saving { return .secondary }
        if navigatingAfterSave { return RunLabTheme.tint }
        if pendingRecord != nil { return RunLabTheme.critical }
        if isLiveConnectionLost { return RunLabTheme.warning }
        if isPostDataSilence { return .secondary }
        if isWaitingForInitialData { return .secondary }
        if captureVM.isRecording && !captureVM.isPaused {
            return RunLabTheme.critical
        }
        if captureVM.isConnected || captureVM.isReplayMode {
            return RunLabTheme.tint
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

    private func clearSavedState() {
        clearSavedStateTask?.cancel()
        clearSavedStateTask = nil
        navigatingAfterSave = false
        if !saving && pendingRecord == nil {
            frozenElapsedSeconds = nil
        }
    }

    private func endAndSave() async {
        guard !saving, pendingRecord == nil else { return }
        clearSavedState()
        frozenElapsedSeconds = captureVM.displayElapsedSeconds(at: Date())
        saving = true
        guard let record = await captureVM.stopAndFinalize(), record.captureMode == .ftmsLive else {
            frozenElapsedSeconds = nil
            saving = false
            return
        }
        await performSave(record)
    }

    private func save(_ record: TreadmillSessionRecord) async {
        guard !saving, record.captureMode == .ftmsLive else { return }
        clearSavedState()
        saving = true
        await performSave(record)
    }

    private func performSave(_ record: TreadmillSessionRecord) async {
        var record = record
        record.activity = activity
        pendingRecord = record
        do {
            let saved = try await appStore.saveRecordedTreadmillSession(record, title: "Treadmill \(activity.name)")
            pendingRecord = nil
            saveError = nil
            navigatingAfterSave = true
            saving = false
            onSavedSession(saved.id)
            clearSavedStateTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                navigatingAfterSave = false
                frozenElapsedSeconds = nil
                clearSavedStateTask = nil
            }
        } catch {
            saveError = error.localizedDescription
            saving = false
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
        case .strong: RunLabTheme.tint
        case .fair: RunLabTheme.warning
        case .weak: .secondary
        }
    }
}
