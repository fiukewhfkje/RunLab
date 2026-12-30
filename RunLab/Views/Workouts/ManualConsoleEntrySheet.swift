import RunLabCore
import SwiftUI

struct ManualConsoleEntrySheet: View {
    private enum Field: Hashable {
        case title, machine, minutes, seconds, distance, grade, calibration, notes
    }

    @Bindable var appStore: RunLabAppStore
    let existingSessionID: UUID?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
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
        let trimmedDistance = distance.trimmingCharacters(in: .whitespaces)
        guard !trimmedMinutes.isEmpty || !trimmedDistance.isEmpty else { return nil }
        if !trimmedMinutes.isEmpty {
            guard let m = Int(trimmedMinutes), m >= 0 else { return "Invalid minutes" }
            guard let s = Int(trimmedSeconds), (0..<60).contains(s) else { return "Seconds: 0–59" }
            let total = Double(m) * 60 + Double(s)
            if total < 60 { return "Min 1 minute" }
            if total > 604800 { return "Max 7 days" }
        }
        if !trimmedDistance.isEmpty {
            guard let value = decimal(trimmedDistance), value > 0 else { return "Distance must be > 0" }
            let meters = value * (units == .metric ? 1000 : RunLabFormatting.metersPerMile)
            guard meters.isFinite else { return "Invalid distance" }
        }
        return nil
    }

    private var inclineValidationMessage: String? {
        let trimmed = grade.trimmingCharacters(in: .whitespaces)
        guard hasGrade, !trimmed.isEmpty, decimal(trimmed) == nil else { return nil }
        return "Invalid incline %"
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
                if appStore.isDemoMode {
                    Label("Demo Mode", systemImage: "testtube.2")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(RunLabTheme.warning)
                }

                Section("Run") {
                    TextField("Title", text: $title)
                        .focused($focusedField, equals: .title)
                    DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    TextField("Treadmill (optional)", text: $machine)
                        .focused($focusedField, equals: .machine)
                }

                Section {
                    field("Minutes", text: $minutes, keyboard: .numberPad, focus: .minutes)
                    field("Seconds", text: $seconds, keyboard: .numberPad, focus: .seconds)
                    field("Distance (\(units.distanceUnitShort))", text: $distance, keyboard: .decimalPad, focus: .distance)
                } header: {
                    Text("Totals")
                } footer: {
                    if let message = consoleTotalsValidationMessage {
                        Text(message)
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }

                Section {
                    Toggle("Incline", isOn: $hasGrade)
                    if hasGrade {
                        field("Average (%)", text: $grade, keyboard: .numbersAndPunctuation, focus: .grade)
                    }
                    Toggle("Constant speed & grade", isOn: $constant)
                } footer: {
                    if let message = inclineValidationMessage {
                        Text(message)
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }

                Section("Notes") {
                    condition("Fan", value: $fan)
                    condition("Rails", value: $rail)
                    TextField("Calibration", text: $calibration, axis: .vertical)
                        .focused($focusedField, equals: .calibration)
                    TextField("Session notes", text: $notes, axis: .vertical)
                        .focused($focusedField, equals: .notes)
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
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .onAppear(perform: load)
            .alert("Save Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType, focus: Field) -> some View {
        LabeledContent(label) {
            TextField(label, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(label)
        }
    }

    private func condition(_ label: String, value: Binding<Bool?>) -> some View {
        Picker(label, selection: value) {
            Text("—").tag(nil as Bool?)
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
