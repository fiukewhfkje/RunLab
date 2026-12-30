import RunLabCore
import SwiftUI

struct ManualConsoleEntrySheet: View {
    private enum Field: Hashable {
        case title, machine, minutes, seconds, distance, grade, calibration, notes
    }

    private struct Snapshot: Equatable {
        var title: String
        var start: Date
        var minutes: String
        var seconds: String
        var distance: String
        var hasGrade: Bool
        var grade: String
        var constant: Bool
        var machine: String
        var fan: Bool?
        var rail: Bool?
        var calibration: String
        var notes: String
    }

    @Bindable var appStore: RunLabAppStore
    let existingSessionID: UUID?
    var focusIncline: Bool = false

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var title = ""
    @State private var start = Date.now
    @State private var minutes = ""
    @State private var seconds = ""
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
    @State private var initialSnapshot: Snapshot?
    @State private var confirmDiscard = false

    private var units: UnitPreference { appStore.preferences.units }
    private var existing: MatchedRunSession? { existingSessionID.flatMap(appStore.session(byID:)) }

    private var currentSnapshot: Snapshot {
        Snapshot(
            title: title, start: start, minutes: minutes, seconds: seconds,
            distance: distance, hasGrade: hasGrade, grade: grade, constant: constant,
            machine: machine, fan: fan, rail: rail, calibration: calibration, notes: notes
        )
    }

    private var hasUnsavedChanges: Bool {
        guard let initialSnapshot else { return false }
        return currentSnapshot != initialSnapshot
    }

    private var fieldOrder: [Field] {
        var order: [Field] = [.title, .machine, .minutes, .seconds, .distance]
        if hasGrade {
            order.append(.grade)
        }
        order.append(contentsOf: [.calibration, .notes])
        return order
    }

    private func moveFocus(by delta: Int) {
        let order = fieldOrder
        guard let current = focusedField, let idx = order.firstIndex(of: current) else { return }
        let next = idx + delta
        guard order.indices.contains(next) else { return }
        focusedField = order[next]
    }

    private var canMoveFocusBack: Bool {
        guard let current = focusedField, let idx = fieldOrder.firstIndex(of: current) else { return false }
        return idx > 0
    }

    private var canMoveFocusForward: Bool {
        guard let current = focusedField, let idx = fieldOrder.firstIndex(of: current) else { return false }
        return idx < fieldOrder.count - 1
    }

    private func decimal(_ text: String) -> Double? {
        let decimalSeparator = Locale.current.decimalSeparator ?? "."
        let groupingSeparator = Locale.current.groupingSeparator ?? ","
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "\u{00A0}", with: "")
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
        if groupingSeparator != decimalSeparator {
            cleaned = cleaned.replacingOccurrences(of: groupingSeparator, with: "")
        }
        let normalized = cleaned.replacingOccurrences(of: decimalSeparator, with: ".")
        guard !normalized.isEmpty,
              normalized.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }),
              let value = Double(normalized), value.isFinite else { return nil }
        return value
    }

    private var parsedMinutes: Int? {
        let trimmed = minutes.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return seconds.trimmingCharacters(in: .whitespaces).isEmpty ? nil : 0
        }
        guard let m = Int(trimmed), m >= 0 else { return nil }
        return m
    }

    private var parsedSeconds: Int? {
        let trimmed = seconds.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let s = Int(trimmed), (0..<60).contains(s) else { return nil }
        return s
    }

    private var duration: Double? {
        guard let m = parsedMinutes, let s = parsedSeconds else { return nil }
        let total = Double(m) * 60 + Double(s)
        return (60...604800).contains(total) ? total : nil
    }

    private var distanceMeters: Double? {
        guard let value = decimal(distance), value > 0 else { return nil }
        let meters = value * (units == .metric ? 1000 : RunLabFormatting.metersPerMile)
        return meters.isFinite ? meters : nil
    }

    private var impliedPaceText: String {
        guard let duration, let meters = distanceMeters, duration > 0 else { return "—" }
        return RunLabFormatting.formatPace(metersPerSecond: meters / duration, units: units)
    }

    private var consoleTotalsValidationMessage: String? {
        let trimmedMinutes = minutes.trimmingCharacters(in: .whitespaces)
        let trimmedSeconds = seconds.trimmingCharacters(in: .whitespaces)
        let trimmedDistance = distance.trimmingCharacters(in: .whitespaces)
        guard !trimmedMinutes.isEmpty || !trimmedSeconds.isEmpty || !trimmedDistance.isEmpty else { return nil }
        if !trimmedMinutes.isEmpty || !trimmedSeconds.isEmpty {
            guard let m = parsedMinutes else { return "Invalid minutes" }
            guard let s = parsedSeconds else { return "Seconds: 0–59" }
            let total = Double(m) * 60 + Double(s)
            if total < 60 { return "Min 1 minute" }
            if total > 604800 { return "Max 7 days" }
        }
        if !trimmedDistance.isEmpty {
            guard let meters = distanceMeters, meters > 0 else { return "Distance must be > 0" }
        }
        return nil
    }

    private var inclineValidationMessage: String? {
        let trimmed = grade.trimmingCharacters(in: .whitespaces)
        guard hasGrade, !trimmed.isEmpty else { return nil }
        guard let value = decimal(trimmed) else { return "Invalid incline %" }
        guard (-15...30).contains(value) else { return "Incline must be between -15% and 30%" }
        return nil
    }

    private var entry: ManualConsoleEntry? {
        guard let duration, let meters = distanceMeters else { return nil }
        let incline = hasGrade ? decimal(grade) : nil
        if hasGrade {
            guard let incline, (-15...30).contains(incline) else { return nil }
        }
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
                Section("Run") {
                    TextField("Title", text: $title)
                        .focused($focusedField, equals: .title)
                    DatePicker("Start", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    TextField("Treadmill (optional)", text: $machine)
                        .focused($focusedField, equals: .machine)
                }

                Section {
                    field("Minutes", placeholder: "0", text: $minutes, keyboard: .numberPad, focus: .minutes)
                    field("Seconds", placeholder: "0", text: $seconds, keyboard: .numberPad, focus: .seconds)
                    field("Distance (\(units.distanceUnitShort))", placeholder: "0.00", text: $distance, keyboard: .decimalPad, focus: .distance)
                    LabeledContent("Implied Pace") {
                        Text(impliedPaceText)
                            .fontWeight(.semibold)
                            .foregroundStyle(impliedPaceText == "—" ? Color.secondary : RunLabTheme.speed)
                    }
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
                        field("Average (%)", placeholder: "0.0", text: $grade, keyboard: .numbersAndPunctuation, focus: .grade)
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
            .navigationTitle(
                existing?.treadmillSession?.manualEntry == nil
                    ? (focusIncline ? "Add Incline" : "Log Console")
                    : "Edit Console"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges {
                            confirmDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(entry == nil || saving)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button {
                        moveFocus(by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(!canMoveFocusBack)
                    .accessibilityLabel("Previous field")

                    Button {
                        moveFocus(by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(!canMoveFocusForward)
                    .accessibilityLabel("Next field")

                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving || hasUnsavedChanges)
            .onAppear(perform: load)
            .confirmationDialog("Discard Changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .alert("Save Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func field(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        focus: Field
    ) -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(label)
        }
    }

    private func condition(_ label: String, value: Binding<Bool?>) -> some View {
        Picker(label, selection: value) {
            Text("Not noted").tag(nil as Bool?)
            Text("Yes").tag(Optional(true))
            Text("No").tag(Optional(false))
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        machine = appStore.activeProfile.preferredTreadmillLabel ?? ""
        if let run = existing {
            let treadmill = run.treadmillSession
            title = run.title
            start = min(Date(), treadmill?.startDate ?? run.startDate)
            let total = Int((treadmill?.window.duration ?? run.activeDurationSeconds).rounded())
            minutes = String(total / 60)
            let remainder = total % 60
            seconds = remainder == 0 ? "" : String(remainder)
            notes = run.notes ?? ""
            if let manual = treadmill?.manualEntry {
                let distanceFormat = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
                let gradeFormat = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...10))
                distance = RunLabFormatting.distanceValue(meters: manual.totalDistanceMeters, units: units).formatted(distanceFormat)
                hasGrade = manual.averageInclinePercent != nil
                grade = manual.averageInclinePercent?.formatted(gradeFormat) ?? ""
                constant = manual.isConfirmedConstantWorkload
                machine = manual.machineLabel ?? treadmill?.machineLabel ?? ""
                calibration = manual.calibrationNotes ?? ""
                fan = manual.fanOn
                rail = manual.railUseNoted
            } else if focusIncline {
                if let watchMeters = run.healthKitWorkout?.watchTotalDistanceMeters, watchMeters > 0 {
                    let distanceFormat = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
                    distance = RunLabFormatting.distanceValue(meters: watchMeters, units: units).formatted(distanceFormat)
                }
                hasGrade = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    focusedField = .grade
                }
            }
        }
        initialSnapshot = currentSnapshot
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
