import RunLabCore
import SwiftUI

struct BLEProbeSheet: View {
    @Bindable var captureVM: TreadmillCaptureViewModel
    let units: UnitPreference

    @Environment(\.dismiss) private var dismiss
    @State private var changingReplay = false
    @State private var exportedLogURL: URL?
    @State private var exportError: String?
    private let logExporter = BLERawLogExporter()

    private var busy: Bool {
        captureVM.isRecording || captureVM.connectionState.hasActivePeripheral
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Capability Flags (0x2ACC)") {
                    if captureVM.isReplayMode {
                        Label("Synthetic Replay — Isolated from Real Sessions", systemImage: "testtube.2")
                            .foregroundStyle(RunLabTheme.warning)
                    }
                    if let flags = captureVM.featureFlags, captureVM.isConnected || captureVM.isReplayMode {
                        capability("Average Speed", flags.supportsAverageSpeed)
                        capability("Total Distance", flags.supportsTotalDistance)
                        capability("Inclination", flags.supportsInclination)
                        capability("Elevation Gain", flags.supportsElevationGain)
                        capability("Pace", flags.supportsPace)
                        capability("Heart Rate", flags.supportsHeartRate)
                        capability("Elapsed Time", flags.supportsElapsedTime)
                        capability("Force & Power", flags.supportsForceAndPower)
                        capability("Cadence", flags.supportsCadence)
                        capability("Step Count", flags.supportsStepCount)
                        capability("Expended Energy", flags.supportsExpendedEnergy)
                    } else {
                        Text(captureVM.isConnected ? "No feature flags received." : "Connect a treadmill in Capture or start a replay to read capabilities.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Synthetic Packet Replay Tester") {
                    Picker("Scenario", selection: $captureVM.selectedReplayScenario) {
                        ForEach(FTMSReplayScenario.allCases) { scenario in
                            Text(scenario == .splitPacketsBowFlexStyle ? "Split packets (BowFlex)" : scenario.displayName)
                                .tag(scenario)
                        }
                    }
                    .frame(minHeight: 44)
                    .disabled(changingReplay || captureVM.isReplayMode)
                    if captureVM.isReplayMode {
                        Button("Stop Replay") { changeReplay(start: false) }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                            .disabled(changingReplay)
                    } else {
                        Button("Start Replay") { changeReplay(start: true) }
                            .buttonStyle(RunLabPrimaryButtonStyle())
                            .disabled(changingReplay || busy)
                        if busy {
                            Text("Finish recording and disconnect the treadmill before replaying packets.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if captureVM.isReplayMode || captureVM.isConnected {
                        LabeledContent("Speed", value: captureVM.latestSpeedMetersPerSecond.map {
                            RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units)
                        } ?? "—")
                        LabeledContent("Incline", value: captureVM.latestInclinePercent.map {
                            RunLabFormatting.formatGrade(percent: $0)
                        } ?? "Not reported")
                        if captureVM.isSignalStale {
                            Label("Signal Stale", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(RunLabTheme.warning)
                        }
                    }
                }
                Section("Parser Warnings") {
                    if captureVM.parserWarnings.isEmpty {
                        Text("No warnings").foregroundStyle(.secondary)
                    }
                    ForEach(captureVM.parserWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                    }
                }
                Section("Live Raw Frame Log") {
                    if !captureVM.isReplayMode && !captureVM.isConnected
                        && (!captureVM.diagnosticPackets.isEmpty || !captureVM.parserWarnings.isEmpty) {
                        Text("Retained from the last session or replay until cleared.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Export Raw BLE Log (JSONL)", systemImage: "square.and.arrow.up") {
                        prepareRawLogExport()
                    }
                    .frame(minHeight: 44)
                    .disabled(captureVM.diagnosticPackets.isEmpty && captureVM.parserWarnings.isEmpty && captureVM.featureFlags == nil)
                    .accessibilityHint("Generates a sanitized JSONL diagnostic file without hardware identifiers.")
                    if let url = exportedLogURL {
                        ShareLink(item: url) {
                            Label("Share Ready BLE Log", systemImage: "doc.badge.arrow.up")
                                .frame(minHeight: 44)
                        }
                    }
                    if let exportError {
                        Text(exportError)
                            .font(.footnote)
                            .foregroundStyle(RunLabTheme.critical)
                    }
                    Button("Clear Log", systemImage: "trash", role: .destructive) {
                        clearExportFile()
                        captureVM.clearDiagnostics()
                    }
                    .frame(minHeight: 44)
                    .disabled(captureVM.diagnosticPackets.isEmpty && captureVM.parserWarnings.isEmpty)
                    .accessibilityHint("Clears frames and parser warnings.")
                    if captureVM.diagnosticPackets.isEmpty {
                        Text("No frames received").foregroundStyle(.secondary)
                    }
                    ForEach(captureVM.diagnosticPackets.prefix(100)) { packet in
                        frame(packet)
                    }
                }
            }
            .monospacedDigit()
            .navigationTitle("BLE Probe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: captureVM.isReplayMode) {
                clearExportFile()
            }
            .onDisappear {
                clearExportFile()
            }
        }
    }

    private func prepareRawLogExport() {
        clearExportFile()
        exportError = nil
        do {
            let jsonl = try logExporter.exportJSONL(
                deviceLabel: captureVM.connectedDeviceName ?? "FTMS Treadmill",
                featureFlags: captureVM.featureFlags,
                packets: captureVM.diagnosticPackets,
                parserWarnings: captureVM.parserWarnings,
                isReplay: captureVM.isReplayMode
            )
            exportedLogURL = try logExporter.exportToTemporaryFile(
                jsonl: jsonl,
                isReplay: captureVM.isReplayMode
            )
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func clearExportFile() {
        if let url = exportedLogURL {
            logExporter.cleanup(at: url)
            exportedLogURL = nil
        }
    }

    private func changeReplay(start: Bool) {
        guard !changingReplay else { return }
        changingReplay = true
        Task {
            defer { changingReplay = false }
            if start {
                guard !busy else { return }
                await captureVM.startReplay()
            } else {
                await captureVM.stopReplay()
            }
        }
    }

    private func capability(_ name: String, _ supported: Bool) -> some View {
        HStack {
            Text(name)
            Spacer()
            Image(systemName: supported ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(supported ? RunLabTheme.positiveDelta : Color.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(supported ? "Supported" : "Unsupported")
    }

    private func frame(_ packet: BLEDiagnosticPacket) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text("\(packet.characteristicUUID) · \(packet.receivedAt.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))))")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(packet.rawHex.isEmpty ? "No payload" : packet.rawHex)
                .font(.footnote.monospaced()).textSelection(.enabled)
            Text(packet.summary).font(.subheadline)
            if let warning = packet.warning {
                Text(warning).font(.caption).foregroundStyle(RunLabTheme.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
