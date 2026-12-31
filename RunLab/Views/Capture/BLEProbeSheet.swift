#if DEBUG
import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

struct BLEProbeSheet: View {
    @Bindable var captureVM: TreadmillCaptureViewModel
    let units: UnitPreference

    @Environment(\.dismiss) private var dismiss
    @State private var changingReplay = false
    @State private var showingClearConfirmation = false
    @State private var showCapabilities = false
    @State private var showRawFrames = false
    @State private var showReplay = false
    @State private var exportedLogItem: ExportedLogItem?
    @State private var exportError: String?
    private let logExporter = BLERawLogExporter()

    private var busy: Bool {
        captureVM.isRecording || captureVM.connectionState.hasActivePeripheral
    }

    private var canExport: Bool {
        !captureVM.diagnosticPackets.isEmpty || !captureVM.parserWarnings.isEmpty || captureVM.featureFlags != nil
    }

    private var showsSignalWarning: Bool {
        !captureVM.isReplayMode && (
            (captureVM.isConnected && captureVM.isSignalStale)
                || (captureVM.isRecording && !captureVM.isConnected)
        )
    }

    private var traceStatusText: String {
        if captureVM.isReplayMode {
            return "Synthetic replay active"
        }
        if captureVM.isRecording {
            if !captureVM.isConnected {
                if case .reconnecting = captureVM.connectionState {
                    return "Recording — reconnecting"
                }
                return "Recording — disconnected"
            }
            if captureVM.isSignalStale {
                return "Recording — no new readings"
            }
            if captureVM.isPaused {
                return "Recording paused"
            }
            return "Recording live trace"
        }
        if captureVM.isConnected {
            if captureVM.isSignalStale {
                return "Connected — no new readings"
            }
            return captureVM.diagnosticPackets.isEmpty
                ? "Connected — waiting for packets"
                : "Connected — capturing packets"
        }
        if canExport {
            return "Saved from last session"
        }
        return "Connect to your treadmill to start"
    }

    private var supportedCapabilityCount: Int {
        guard let flags = captureVM.featureFlags else { return 0 }
        return [
            flags.supportsAverageSpeed,
            flags.supportsTotalDistance,
            flags.supportsInclination,
            flags.supportsElevationGain,
            flags.supportsPace,
            flags.supportsHeartRate,
            flags.supportsElapsedTime,
            flags.supportsForceAndPower,
            flags.supportsCadence,
            flags.supportsStepCount,
            flags.supportsExpendedEnergy
        ].filter { $0 }.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        if showsSignalWarning {
                            Label(traceStatusText, systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RunLabTheme.warning)
                        } else {
                            Text(traceStatusText)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(canExport || captureVM.isConnected ? .primary : .secondary)
                        }

                        HStack(spacing: RunLabSpacing.md) {
                            Label(
                                "\(captureVM.diagnosticPackets.count.formatted()) packets",
                                systemImage: "waveform.path"
                            )
                            Label(
                                captureVM.featureFlags == nil ? "No flags yet" : "Flags saved",
                                systemImage: captureVM.featureFlags == nil ? "flag" : "flag.fill"
                            )
                            .foregroundStyle(captureVM.featureFlags == nil ? Color.secondary : RunLabTheme.tint)
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, RunLabSpacing.xs)

                    Button {
                        exportAndShareLog()
                    } label: {
                        Label("Export BLE Trace", systemImage: "square.and.arrow.up")
                            .foregroundStyle(.black)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(RunLabTheme.tint)
                    .disabled(!canExport)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .accessibilityHint("Generates and shares a sanitized JSONL trace file without hardware identifiers.")

                    if let exportError {
                        Text(exportError)
                            .font(.footnote)
                            .foregroundStyle(RunLabTheme.critical)
                    }

                    if !captureVM.diagnosticPackets.isEmpty || !captureVM.parserWarnings.isEmpty {
                        Button(role: .destructive) {
                            showingClearConfirmation = true
                        } label: {
                            Label("Clear Trace", systemImage: "trash")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .accessibilityHint("Clears buffered frames and parser warnings.")
                    }
                } header: {
                    Text("Trace")
                } footer: {
                    Text("Records automatically while connected (up to \(TreadmillCaptureViewModel.defaultMaxDiagnosticPackets.formatted()) packets). Export via AirDrop or Files before starting a new scan or reconnecting.")
                }

                if !captureVM.parserWarnings.isEmpty {
                    Section("Parser Warnings (\(captureVM.parserWarnings.count))") {
                        ForEach(captureVM.parserWarnings, id: \.self) { warning in
                            Label {
                                Text(warning)
                                    .font(.subheadline)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(RunLabTheme.warning)
                            }
                        }
                    }
                }

                Section("Details") {
                    DisclosureGroup(isExpanded: $showCapabilities) {
                        if let flags = captureVM.featureFlags {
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
                            Text("No capability flags received yet.")
                                .foregroundStyle(.secondary)
                        }
                    } label: {
                        LabeledContent(
                            "Capabilities (0x2ACC)",
                            value: captureVM.featureFlags == nil ? "None" : "\(supportedCapabilityCount)/11"
                        )
                    }

                    DisclosureGroup(isExpanded: $showRawFrames) {
                        if captureVM.diagnosticPackets.isEmpty {
                            Text("No frames received")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(captureVM.diagnosticPackets.prefix(100)) { packet in
                                frame(packet)
                            }
                            if captureVM.diagnosticPackets.count > 100 {
                                Text("Showing latest 100 of \(captureVM.diagnosticPackets.count.formatted()). Export includes all buffered packets.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } label: {
                        LabeledContent(
                            "Raw Frames",
                            value: "\(captureVM.diagnosticPackets.count.formatted())"
                        )
                    }

                    DisclosureGroup("Synthetic Replay", isExpanded: $showReplay) {
                        Picker("Scenario", selection: $captureVM.selectedReplayScenario) {
                            ForEach(FTMSReplayScenario.allCases) { scenario in
                                Text(scenario.displayName)
                                    .tag(scenario)
                            }
                        }
                        .frame(minHeight: 44)
                        .disabled(changingReplay || captureVM.isReplayMode)

                        if captureVM.isReplayMode {
                            Button("Stop Replay") {
                                changeReplay(start: false)
                            }
                            .tint(RunLabTheme.tint)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .disabled(changingReplay)
                        } else {
                            Button("Start Replay") {
                                changeReplay(start: true)
                            }
                            .tint(RunLabTheme.tint)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .disabled(changingReplay || busy)

                            if busy {
                                Text("Stop recording and disconnect first.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if captureVM.isReplayMode || captureVM.isConnected {
                            LabeledContent(
                                "Speed",
                                value: captureVM.latestSpeedMetersPerSecond.map {
                                    RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units)
                                } ?? "—"
                            )
                            LabeledContent(
                                "Incline",
                                value: captureVM.latestInclinePercent.map {
                                    RunLabFormatting.formatGrade(percent: $0)
                                } ?? "—"
                            )
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .fontDesign(.rounded)
            .monospacedDigit()
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .navigationTitle("BLE Diagnostics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Clear BLE Trace?",
                isPresented: $showingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear Trace", role: .destructive) {
                    clearExportFile()
                    captureVM.clearDiagnostics()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove all buffered frames and parser warnings?")
            }
            #if canImport(UIKit)
            .sheet(item: $exportedLogItem, onDismiss: clearExportFile) { item in
                BLELogShareSheet(url: item.url)
            }
            #endif
            .onDisappear {
                clearExportFile()
            }
        }
    }

    private func exportAndShareLog() {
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
            let url = try logExporter.exportToTemporaryFile(
                jsonl: jsonl,
                isReplay: captureVM.isReplayMode
            )
            exportedLogItem = ExportedLogItem(url: url)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func clearExportFile() {
        if let item = exportedLogItem {
            logExporter.cleanup(at: item.url)
            exportedLogItem = nil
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
                .foregroundStyle(supported ? RunLabTheme.tint : Color.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(supported ? "Supported" : "Unsupported")
    }

    private func frame(_ packet: BLEDiagnosticPacket) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text("\(packet.characteristicUUID) · \(packet.receivedAt.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))))")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            Text(packet.rawHex.isEmpty ? "No payload" : packet.rawHex)
                .font(.footnote.monospaced())
            Text(packet.summary)
                .font(.subheadline)
            if let warning = packet.warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .contextMenu {
            if !packet.rawHex.isEmpty {
                Button("Copy Hex", systemImage: "doc.on.doc") {
                    copyHex(packet.rawHex)
                }
            }
        }
    }

    private func copyHex(_ hex: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = hex
        #endif
    }
}

private struct ExportedLogItem: Identifiable {
    let id = UUID()
    let url: URL
}

#if canImport(UIKit)
private struct BLELogShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
#endif
