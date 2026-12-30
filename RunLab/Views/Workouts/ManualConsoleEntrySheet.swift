import RunLabCore
import SwiftUI

struct ManualConsoleEntrySheet: View {
    @Bindable var appStore: RunLabAppStore
    let existingSessionID: UUID?

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var start = Date.now
    @State private var minutes = ""
    @State private var seconds = "0"
    @State private var distance = ""
    @State private var hasGrade = false
    @State private var grade = ""
    @State private var constant = false
    @State private var machine = ""
    @State private var fan: Bool?
    @State private var rail: Bool?
    @State private var calibration = ""
    @State private var notes = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var loaded = false

    private var units: UnitPreference { appStore.preferences.units }
    private var existing: MatchedRunSession? { existingSessionID.flatMap(appStore.session(byID:)) }

    private func decimal(_ text: String) -> Double? {
        let separator = Locale.current.decimalSeparator ?? "."
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: separator, with: ".")
        guard normalized.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }),
              let value = Double(normalized), value.isFinite else { return nil }
        return value
    }

    private var duration: Double? {
        let trimmedMinutes = minutes.trimmingCharacters(in: .whitespaces)
        let trimmedSeconds = seconds.trimmingCharacters(in: .whitespaces)
        guard let m = Int(trimmedMinutes), m >= 0,
              let s = Int(trimmedSeconds), (0..<60).contains(s) else { return nil }
        let total = Double(m) * 60 + Double(s)
        return (60...604800).contains(total) ? total : nil
    }

    private var consoleTotalsValidationMessage: String? {
        let trimmedMinutes = minutes.trimmingCharacters(in: .whitespaces)
        let trimmedSeconds = seconds.trimmingCharacters(in: .whitespaces)
        guard let m = Int(trimmedMinutes), m >= 0 else {
            return "Enter a valid number of minutes (0 or greater)."
        }
        guard let s = Int(trimmedSeconds), (0..<60).contains(s) else {
            return "Seconds must be between 0 and 59."
        }
        let total = Double(m) * 60 + Double(s)
        if total < 60 {
            return "Duration must be at least 1 minute."
        }
        if total > 604800 {
            return "Duration must be 7 days or less."
        }
        guard let value = decimal(distance), value > 0 else {
            return "Enter a distance greater than 0."
        }
        let meters = value * (units == .metric ? 1000 : RunLabFormatting.metersPerMile)
        guard meters.isFinite else {
            return "Enter a valid finite distance."
        }
        return nil
    }

    private var inclineValidationMessage: String? {
        guard hasGrade, decimal(grade) == nil else { return nil }
        return "Enter a valid incline percentage or turn off Average Incline."
    }

    private var entry: ManualConsoleEntry? {
        guard let duration, let value = decimal(distance), value > 0 else { return nil }
        let meters = value * (units == .metric ? 1000 : RunLabFormatting.metersPerMile)
        let incline = hasGrade ? decimal(grade) : nil
        guard meters.isFinite, !hasGrade || incline != nil else { return nil }
        return ManualConsoleEntry(
            totalDistanceMeters: meters, averageInclinePercent: incline,
            constantSpeedMetersPerSecond: constant ? meters / duration : nil,
            isConfirmedConstantWorkload: constant,
            machineLabel: machine.isEmpty ? nil : machine,
            calibrationNotes: calibration.isEmpty ? nil : calibration,
            fanOn: fan, railUseNoted: rail
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if appStore.isDemoMode { Text("This entry stays in Demo Mode.").foregroundStyle(RunLabTheme.warning) }
                Section("Run") {
                    TextField("Run title", text: $title)
                    DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    TextField("Machine label (optional)", text: $machine)
                }
                Section {
                    field("Minutes", text: $minutes, keyboard: .numberPad)
                    field("Seconds", text: $seconds, keyboard: .numberPad)
                    field("Distance (\(units.distanceUnitShort))", text: $distance, keyboard: .decimalPad)
                } header: {
                    Text("Console totals")
                } footer: {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        if let message = consoleTotalsValidationMessage {
                            Label(message, systemImage: "exclamationmark.circle")
                                .foregroundStyle(RunLabTheme.warning)
                        }
                        Text("Enter 1 minute to 7 days, with seconds from 0 to 59, and a positive distance.")
                    }
                }
                Section {
                    Toggle("Average incline recorded", isOn: $hasGrade)
                    if hasGrade { field("Incline (%)", text: $grade, keyboard: .numbersAndPunctuation) }
                    Toggle("Confirmed constant speed & grade", isOn: $constant)
                } footer: {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        if let message = inclineValidationMessage {
                            Label(message, systemImage: "exclamationmark.circle")
                                .foregroundStyle(RunLabTheme.warning)
                        }
                        Text("Leave incline off if unknown — RunLab never assumes 0%. Confirm a constant workload only if both settings stayed fixed throughout the run.")
                    }
                }
                Section("Experiment notes") {
                    condition("Fan on", value: $fan)
                    condition("Rail use", value: $rail)
                    TextField("Calibration notes", text: $calibration, axis: .vertical)
                    TextField("Session notes", text: $notes, axis: .vertical)
                }
            }
            .monospacedDigit()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing?.treadmillSession?.manualEntry == nil ? "Log Console" : "Edit Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(entry == nil || saving)
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .onAppear(perform: load)
            .alert("Couldn’t save run", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        LabeledContent(label) {
            TextField(label, text: text).keyboardType(keyboard).multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
        }
    }

    private func condition(_ label: String, value: Binding<Bool?>) -> some View {
        Picker(label, selection: value) {
            Text("Unknown").tag(nil as Bool?)
            Text("Yes").tag(Optional(true))
            Text("No").tag(Optional(false))
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        machine = appStore.activeProfile.preferredTreadmillLabel ?? ""
        guard let run = existing else { return }
        let treadmill = run.treadmillSession
        title = run.title
        start = treadmill?.startDate ?? run.startDate
        let total = Int((treadmill?.window.duration ?? run.activeDurationSeconds).rounded())
        minutes = String(total / 60)
        seconds = String(total % 60)
        notes = run.notes ?? ""
        guard let manual = treadmill?.manualEntry else { return }
        let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...10))
        distance = RunLabFormatting.distanceValue(meters: manual.totalDistanceMeters, units: units).formatted(format)
        hasGrade = manual.averageInclinePercent != nil
        grade = manual.averageInclinePercent?.formatted(format) ?? ""
        constant = manual.isConfirmedConstantWorkload
        machine = manual.machineLabel ?? treadmill?.machineLabel ?? ""
        calibration = manual.calibrationNotes ?? ""
        fan = manual.fanOn
        rail = manual.railUseNoted
    }

    private func save() {
        guard !saving, let entry, let duration else { return }
        if existingSessionID != nil && (existing == nil || existing?.treadmillSession.map({ $0.manualEntry == nil }) == true) {
            failure = "The run is unavailable or already has a treadmill recording."
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await appStore.saveManualConsoleEntry(
                    forSessionID: existingSessionID, title: title, startDate: start,
                    durationSeconds: duration, entry: entry, notes: notes
                )
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
