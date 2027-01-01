import RunLabCore
import SwiftUI

struct ManualConsoleEntrySheet: View {
    private enum Field: Hashable {
        case grade, distance, minutes, seconds, notes
    }

    private struct Snapshot: Equatable {
        var activity: WorkoutActivity
        var isOutdoor: Bool
        var start: Date
        var minutes: String
        var seconds: String
        var distance: String
        var grade: String
        var notes: String
    }

    @Bindable var appStore: RunLabAppStore
    let existingSessionID: UUID?
    var onOpenHealth: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focusedField: Field?
    @State private var activity = WorkoutActivity.running
    @State private var isOutdoor = false
    @State private var start = Date.now
    @State private var minutes = ""
    @State private var seconds = ""
    @State private var distance = ""
    @State private var grade = ""
    @State private var notes = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var healthFailure: String?
    @State private var linkFailed = false
    @State private var loaded = false
    @State private var initialSnapshot: Snapshot?
    @State private var prefilledDistanceMeters: Double?
    @State private var prefilledInclinePercent: Double?
    @State private var prefilledDurationSeconds: Double?
    @State private var confirmDiscard = false

    private var units: UnitPreference { appStore.preferences.units }
    private var existing: MatchedRunSession? { existingSessionID.flatMap(appStore.session(byID:)) }
    private var isStandaloneManual: Bool {
        guard let existing else { return true }
        return existing.isManualOnly
    }
    private var showsInclineField: Bool { isStandaloneManual ? !isOutdoor : true }

    private var currentSnapshot: Snapshot {
        Snapshot(
            activity: activity,
            isOutdoor: isOutdoor,
            start: start,
            minutes: minutes,
            seconds: seconds,
            distance: distance,
            grade: grade,
            notes: notes
        )
    }

    private var hasUnsavedChanges: Bool {
        guard let initialSnapshot else { return false }
        return currentSnapshot != initialSnapshot
    }

    private var fieldOrder: [Field] {
        var fields: [Field] = [.distance]
        if isStandaloneManual { fields += [.minutes, .seconds] }
        if showsInclineField { fields.append(.grade) }
        return fields + [.notes]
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
        RunLabFormatting.parseDecimal(text)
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
        if let prefilledDurationSeconds,
           let initialSnapshot,
           minutes == initialSnapshot.minutes,
           seconds == initialSnapshot.seconds {
            return prefilledDurationSeconds
        }
        guard let m = parsedMinutes, let s = parsedSeconds else { return nil }
        let total = Double(m) * 60 + Double(s)
        return (60...604800).contains(total) ? total : nil
    }

    private var distanceMeters: Double? {
        if let prefilledDistanceMeters,
           let initialSnapshot,
           distance == initialSnapshot.distance {
            return prefilledDistanceMeters
        }
        guard let value = decimal(distance), value > 0 else { return nil }
        let meters = value * (units == .metric ? 1000 : RunLabFormatting.metersPerMile)
        return meters.isFinite ? meters : nil
    }

    private var parsedIncline: (value: Double?, valid: Bool) {
        if !showsInclineField { return (nil, true) }
        if let prefilledInclinePercent,
           let initialSnapshot,
           grade == initialSnapshot.grade {
            return (prefilledInclinePercent, true)
        }
        let trimmed = grade.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return (nil, true) }
        guard let value = decimal(trimmed), (-15...30).contains(value) else { return (nil, false) }
        return (value, true)
    }

    private var impliedSpeed: Double? {
        guard let duration, let meters = distanceMeters, duration > 0 else { return nil }
        return meters / duration
    }

    private var validationMessage: String? {
        let trimmedMinutes = minutes.trimmingCharacters(in: .whitespaces)
        let trimmedSeconds = seconds.trimmingCharacters(in: .whitespaces)
        let trimmedDistance = distance.trimmingCharacters(in: .whitespaces)
        if !isStandaloneManual, duration == nil { return "Moving time is unavailable." }
        if isStandaloneManual, !trimmedMinutes.isEmpty || !trimmedSeconds.isEmpty {
            guard let m = parsedMinutes else { return "Invalid minutes." }
            guard let s = parsedSeconds else { return "Enter 0–59 seconds." }
            let total = Double(m) * 60 + Double(s)
            if total < 60 { return "Enter at least a minute." }
            if total > 604800 { return "Enter up to 7 days." }
        }
        if !trimmedDistance.isEmpty {
            guard let meters = distanceMeters, meters > 0 else { return "Enter a positive distance." }
        }
        if showsInclineField && !parsedIncline.valid {
            return "Incline must be −15% to 30%."
        }
        return nil
    }

    private var saveDisabledHint: String {
        if saving { return "Saving workout." }
        if let message = validationMessage { return message }
        if distanceMeters == nil { return "Enter a distance to save." }
        if duration == nil {
            return isStandaloneManual ? "Enter at least a minute to save." : "Moving time is unavailable."
        }
        return ""
    }

    private var entry: ManualConsoleEntry? {
        guard duration != nil, let meters = distanceMeters, parsedIncline.valid else { return nil }
        let outdoor = isStandaloneManual && isOutdoor
        if !outdoor, var previous = existing?.treadmillSession?.manualEntry, !previous.isOutdoor {
            if previous.totalDistanceMeters != meters || previous.averageInclinePercent != parsedIncline.value ||
                duration != prefilledDurationSeconds {
                previous.isConfirmedConstantWorkload = false
                previous.constantSpeedMetersPerSecond = nil
                previous.enteredAt = Date()
            }
            previous.totalDistanceMeters = meters
            previous.averageInclinePercent = parsedIncline.value
            return previous
        }
        let label = appStore.activeProfile.preferredTreadmillLabel
        return ManualConsoleEntry(
            totalDistanceMeters: meters,
            averageInclinePercent: parsedIncline.value,
            machineLabel: outdoor || label?.isEmpty != false ? nil : label,
            outdoor: outdoor ? true : nil
        )
    }

    private var navigationTitleText: String {
        if existing == nil { return "Log Workout" }
        if existing?.treadmillSession?.manualEntry == nil { return "Treadmill Details" }
        return "Edit Workout"
    }

    var body: some View {
        NavigationStack {
            Form {
                if isStandaloneManual {
                    Section {
                        if existing == nil {
                            TreadmillActivityPicker(activity: $activity)
                        }
                        Picker("Location", selection: $isOutdoor) {
                            Text("Indoor").tag(false)
                            Text("Outdoor").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel("Workout location")
                    } footer: {
                        if existing?.exportedWorkoutID != nil { Text("Edits apply only in RunLab.") }
                    }
                }

                Section {
                    field("Distance (\(units.distanceUnitShort))", placeholder: "0.00", text: $distance, keyboard: .decimalPad, focus: .distance)
                    if isStandaloneManual {
                        durationRows
                    } else if let duration {
                        LabeledContent("Moving Time", value: RunLabFormatting.formatDuration(seconds: duration))
                    }
                    if showsInclineField {
                        field("Incline (%)", placeholder: "0.0", text: $grade, keyboard: .numbersAndPunctuation, focus: .grade)
                    }
                    if let impliedSpeed {
                        LabeledContent("Pace", value: RunLabFormatting.formatPace(metersPerSecond: impliedSpeed, units: units))
                        LabeledContent("Avg Speed", value: RunLabFormatting.formatSpeed(metersPerSecond: impliedSpeed, units: units))
                    }
                } footer: {
                    if let message = validationMessage {
                        Label {
                            Text(message)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .foregroundStyle(RunLabTheme.warning)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Validation issue: \(message)")
                    }
                }

                Section {
                    if existing == nil {
                        DatePicker("Ended", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                            .accessibilityLabel("Workout end time")
                    }
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focusedField, equals: .notes)
                        .accessibilityLabel("Notes")
                        .accessibilityHint("Optional workout notes.")
                }
            }
            .monospacedDigit()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges {
                            focusedField = nil
                            confirmDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        if saving {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityHidden(true)
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(entry == nil || saving)
                    .accessibilityLabel(saving ? "Saving…" : "Save")
                    .accessibilityHint(saveDisabledHint)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button { moveFocus(by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(!canMoveFocusBack)
                        .accessibilityLabel("Previous field")

                    Button { moveFocus(by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(!canMoveFocusForward)
                        .accessibilityLabel("Next field")

                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving || hasUnsavedChanges)
            .onAppear(perform: load)
            .onChange(of: isOutdoor) { _, outdoor in
                if outdoor && focusedField == .grade { focusedField = nil }
            }
            .confirmationDialog("Discard Changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .alert(linkFailed ? "Workout Saved" : "Saved in RunLab Only", isPresented: .init(
                get: { healthFailure != nil }, set: { if !$0 { healthFailure = nil } }
            )) {
                if !linkFailed {
                    Button("Open Health") {
                        if let onOpenHealth {
                            onOpenHealth()
                        } else {
                            RunLabTheme.openAppleHealth()
                        }
                        dismiss()
                    }
                }
                Button("Done") { dismiss() }
            } message: { Text(healthFailure ?? "") }
            .alert("Save Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
        .preferredColorScheme(appStore.preferences.appearance.preferredColorScheme)
    }

    @ViewBuilder
    private var durationRows: some View {
        if dynamicTypeSize >= .xxLarge {
            field("Minutes", placeholder: "0", text: $minutes, keyboard: .numberPad, focus: .minutes)
            field("Seconds", placeholder: "00", text: $seconds, keyboard: .numberPad, focus: .seconds)
        } else {
            LabeledContent("Time") {
                HStack(spacing: RunLabSpacing.md) {
                    durationUnitField("0", text: $minutes, unit: "min", label: "Minutes", focus: .minutes)
                    durationUnitField("00", text: $seconds, unit: "sec", label: "Seconds", focus: .seconds)
                }
            }
        }
    }

    private func durationUnitField(
        _ placeholder: String,
        text: Binding<String>,
        unit: String,
        label: String,
        focus: Field
    ) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            TextField(placeholder, text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 44, maxWidth: 68, minHeight: 44)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(label)
            Text(unit)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize()
                .contentShape(Rectangle())
                .onTapGesture { focusedField = focus }
                .accessibilityHidden(true)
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
                .frame(minHeight: 44)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(label)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let distanceFormat = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
        let gradeFormat = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...1))

        if let run = existing {
            let treadmill = run.treadmillSession
            activity = run.activity
            isOutdoor = run.isManualOnly && treadmill?.manualEntry?.isOutdoor == true
            start = min(Date(), treadmill?.startDate ?? run.startDate)
            let exactDuration = run.activeDurationSeconds
            if exactDuration.isFinite, exactDuration > 0, exactDuration <= 604800,
               !run.isManualOnly || exactDuration >= 60 {
                prefilledDurationSeconds = exactDuration
                let total = Int(exactDuration.rounded())
                minutes = String(total / 60)
                let remainder = total % 60
                seconds = remainder == 0 ? "" : String(format: "%02d", remainder)
            }
            notes = run.notes ?? ""
            if let manual = treadmill?.manualEntry {
                if manual.totalDistanceMeters.isFinite, manual.totalDistanceMeters > 0 {
                    prefilledDistanceMeters = manual.totalDistanceMeters
                    distance = RunLabFormatting.distanceValue(meters: manual.totalDistanceMeters, units: units).formatted(distanceFormat)
                }
                if !isOutdoor,
                   let incline = manual.averageInclinePercent,
                   incline.isFinite,
                   (-15...30).contains(incline) {
                    prefilledInclinePercent = incline
                    grade = incline.formatted(gradeFormat)
                }
            }
        }
        initialSnapshot = currentSnapshot
    }

    private func save() {
        guard !saving, healthFailure == nil, !linkFailed, let entry, let duration else { return }
        if existingSessionID != nil && existing == nil {
            failure = "This workout is no longer available."
            return
        }
        if existing?.treadmillSession.map({ $0.manualEntry == nil }) == true {
            failure = "This workout already has a saved treadmill recording."
            return
        }
        focusedField = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                let runTitle = existing?.hasDistinctDisplayTitle == true ? existing?.title ?? "" : ""
                let saved = try await appStore.saveManualConsoleEntry(
                    forSessionID: existingSessionID,
                    title: runTitle,
                    startDate: existingSessionID == nil ? start.addingTimeInterval(-duration) : start,
                    durationSeconds: duration,
                    entry: entry,
                    activity: existing?.activity ?? activity,
                    notes: existingSessionID == nil ? (note.isEmpty ? nil : note) : note
                )
                if existingSessionID == nil && !saved.isDemo && saved.exportedWorkoutID == nil {
                    healthFailure = appStore.statusNotice?.detail ?? "Couldn’t save to Apple Health."
                    appStore.dismissStatusNotice()
                    return
                }
                dismiss()
            } catch ManualSaveError.healthLinkNotSaved {
                linkFailed = true
                healthFailure = "Both apps saved the workout, but RunLab couldn’t link them. Delete the Health copy separately if needed."
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

struct TreadmillActivityPicker: View {
    @Binding var activity: WorkoutActivity

    var body: some View {
        Picker("Treadmill activity", selection: $activity) {
            Text("Run").tag(WorkoutActivity.running)
            Text("Walk").tag(WorkoutActivity.walking)
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Workout type")
    }
}
