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
    @State private var exportedLogItem: ExportedLogItem?
    @State private var exportError: String?
    private let logExporter = BLERawLogExporter()

    private var busy: Bool {
        captureVM.isRecording || captureVM.connectionState.hasActivePeripheral
    }

    private var canExport: Bool {
        !captureVM.diagnosticPackets.isEmpty || !captureVM.parserWarnings.isEmpty || captureVM.featureFlags != nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Synthetic Replay") {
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
                        if captureVM.isSignalStale {
                            Label("Signal paused", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(RunLabTheme.warning)
                        }
                    }
                }

                Section("Capabilities (0x2ACC)") {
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
                        Text(captureVM.isConnected || captureVM.isReplayMode ? "No flags received" : "Connect or start a replay.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !captureVM.parserWarnings.isEmpty {
                    Section("Parser Warnings") {
                        ForEach(captureVM.parserWarnings, id: \.self) { warning in
                            Label {
                                Text(warning)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(RunLabTheme.warning)
                            }
                        }
                    }
                }

                Section {
                    if !captureVM.isReplayMode && !captureVM.isConnected
                        && (!captureVM.diagnosticPackets.isEmpty || !captureVM.parserWarnings.isEmpty) {
                        Text("Previous session or replay")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        exportAndShareLog()
                    } label: {
                        Label("Export BLE Log", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .tint(RunLabTheme.tint)
                    .disabled(!canExport)
                    .accessibilityHint("Generates and shares a sanitized JSONL diagnostic file without hardware identifiers.")

                    if let exportError {
                        Text(exportError)
                            .font(.footnote)
                            .foregroundStyle(RunLabTheme.critical)
                    }

                    Button(role: .destructive) {
                        showingClearConfirmation = true
                    } label: {
                        Label("Clear Log", systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .disabled(captureVM.diagnosticPackets.isEmpty && captureVM.parserWarnings.isEmpty)
                    .accessibilityHint("Clears frames and parser warnings.")

                    if captureVM.diagnosticPackets.isEmpty {
                        Text("No frames received")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(captureVM.diagnosticPackets.prefix(100)) { packet in
                        frame(packet)
                    }
                } header: {
                    Text("Raw Frames")
                } footer: {
                    if captureVM.diagnosticPackets.count > 100 {
                        Text("Latest 100 of \(captureVM.diagnosticPackets.count) frames")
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
                "Clear BLE Log?",
                isPresented: $showingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear Log", role: .destructive) {
                    clearExportFile()
                    captureVM.clearDiagnostics()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove all frames and parser warnings?")
            }
            #if canImport(UIKit)
            .sheet(item: $exportedLogItem, onDismiss: clearExportFile) { item in
                BLELogShareSheet(url: item.url)
            }
            #endif
            .onChange(of: captureVM.isReplayMode) {
                clearExportFile()
            }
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
