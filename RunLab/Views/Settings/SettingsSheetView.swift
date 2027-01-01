import RunLabCore
import SwiftUI

struct SettingsSheetView: View {
    @Bindable var appStore: RunLabAppStore

    let healthService: HealthKitService
    let onOpenHealth: () -> Void
    private var healthAvailable: Bool { healthService.isHealthDataAvailable }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss

    private enum Field { case age, maximum }
    @FocusState private var focusedField: Field?

    @State private var edits: [Field: String] = [:]
    @State private var isSaving = false
    @State private var savePending = false
    @State private var closeAfterSave = false
    @State private var saveError: String?
    @State private var stepperSaveTask: Task<Void, Never>?

    @State private var isShowingDeleteConfirmation = false
    @State private var deleteErrorMessage: String?
    @State private var showingProfileAlert = false

    private var unitsBinding: Binding<UnitPreference> {
        Binding(
            get: { appStore.preferences.units },
            set: { newValue in
                Task { await appStore.updateUnits(newValue) }
            }
        )
    }

    private var appearanceBinding: Binding<AppearancePreference> {
        Binding(
            get: { appStore.preferences.appearance },
            set: { newValue in
                Task { await appStore.updateAppearance(newValue) }
            }
        )
    }

    private func value(_ field: Field) -> String {
        if let edit = edits[field] { return edit }
        let profile = appStore.preferences.profile
        switch field {
        case .age: return profile.ageYears.map(String.init) ?? ""
        case .maximum: return profile.customMaxHeartRateBPM.map { $0.formatted(.number.grouping(.never)) } ?? ""
        }
    }

    private func binding(_ field: Field) -> Binding<String> {
        Binding(get: { value(field) }, set: { edits[field] = $0 })
    }

    private var ageStepperBinding: Binding<Int> {
        Binding(
            get: { Int(value(.age).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 18 },
            set: { age in
                let trimmed = value(.age).trimmingCharacters(in: .whitespacesAndNewlines)
                edits[.age] = Int(trimmed) == nil ? "18" : String(age)
                scheduleStepperSave()
            }
        )
    }

    private func scheduleStepperSave() {
        stepperSaveTask?.cancel()
        stepperSaveTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            stepperSaveTask = nil
            saveProfile()
        }
    }

    private var parsedProfile: (profile: UserPhysiologyProfile?, error: String?) {
        var profile = appStore.preferences.profile
        for (field, edit) in edits {
            let text = edit.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case .age:
                let age = Int(text)
                guard text.isEmpty || age.map({ (10...95).contains($0) }) == true else {
                    return (nil, "Age must be between 10 and 95.")
                }
                profile.ageYears = age
            case .maximum:
                let bpm = RunLabFormatting.parseDecimal(text)
                guard text.isEmpty || bpm.map({ (130.0...230.0).contains($0) }) == true else {
                    return (nil, "Max HR must be between 130 and 230 bpm.")
                }
                profile.customMaxHeartRateBPM = bpm
            }
        }
        return (profile, nil)
    }

    private func saveProfile(close: Bool = false) {
        stepperSaveTask?.cancel()
        stepperSaveTask = nil
        if close { closeAfterSave = true }
        guard !isSaving else {
            savePending = true
            return
        }
        savePending = false
        guard let profile = parsedProfile.profile else {
            closeAfterSave = false
            return
        }
        guard profile != appStore.preferences.profile || saveError != nil else {
            edits.removeAll()
            if closeAfterSave {
                closeAfterSave = false
                if !appStore.isDeletingAll { dismiss() }
            }
            return
        }

        let submitted = edits
        isSaving = true
        Task {
            let saved = await appStore.editProfile { current in
                if submitted[.age] != nil { current.ageYears = profile.ageYears }
                if submitted[.maximum] != nil { current.customMaxHeartRateBPM = profile.customMaxHeartRateBPM }
            }
            if saved {
                saveError = nil
                for (field, text) in submitted where edits[field] == text {
                    edits[field] = nil
                }
                isSaving = false
                if closeAfterSave || savePending { saveProfile() }
            } else {
                isSaving = false
                closeAfterSave = false
                saveError = "Profile changes weren’t saved."
            }
        }
    }

    private func discardAndClose() {
        guard !appStore.isDeletingAll else { return }
        closeAfterSave = false
        stepperSaveTask?.cancel()
        stepperSaveTask = nil
        edits.removeAll()
        saveError = nil
        focusedField = nil
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                displayAndUnitsSection
                physiologyProfileSection
                appleHealthSection
                storageSection
            }
            .disabled(appStore.isDeletingAll)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
                #endif
                if !edits.isEmpty || saveError != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            discardAndClose()
                        }
                        .disabled(isSaving || appStore.isDeletingAll)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        focusedField = nil
                        if parsedProfile.profile == nil {
                            showingProfileAlert = true
                        } else {
                            saveProfile(close: true)
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(appStore.isDeletingAll)
                }
            }
            .onChange(of: focusedField) { previous, _ in
                if previous != nil { saveProfile() }
            }
            .onSubmit { focusedField = nil }
            .interactiveDismissDisabled(appStore.isDeletingAll || isSaving || !edits.isEmpty || saveError != nil)
            .onDisappear {
                stepperSaveTask?.cancel()
                stepperSaveTask = nil
                if !edits.isEmpty { saveProfile() }
            }
            .confirmationDialog(
                "Delete All Saved Workouts?",
                isPresented: $isShowingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete All Saved Workouts", role: .destructive) {
                    guard !isSaving, !closeAfterSave else { return }
                    Task {
                        do {
                            try await appStore.deleteAllRealSessions()
                            deleteErrorMessage = nil
                        } catch {
                            deleteErrorMessage = error.localizedDescription
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Apple Health keeps its originals. Manual entries and notes can’t be restored.")
            }
            .alert("Error", isPresented: Binding(
                get: { deleteErrorMessage != nil },
                set: { if !$0 { deleteErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteErrorMessage ?? "Could not delete local workouts.")
            }
            .alert("Check Profile", isPresented: $showingProfileAlert) {
                Button("Edit", role: .cancel) {}
                Button("Discard & Close", role: .destructive) {
                    discardAndClose()
                }
            } message: {
                Text(parsedProfile.error ?? "Check your Age and Max HR values.")
            }
        }
    }

    private var displayAndUnitsSection: some View {
        Section("Display & Units") {
            #if PERSONAL
            RecorderModePicker()
            #endif

            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                Text("Units")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Units", selection: unitsBinding) {
                    Text("Imperial").tag(UnitPreference.imperial)
                    Text("Metric").tag(UnitPreference.metric)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Measurement units")
            }
            .padding(.vertical, 6)

            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                Text("Appearance")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Appearance", selection: appearanceBinding) {
                    Text("Dark").tag(AppearancePreference.dark)
                    Text("Light").tag(AppearancePreference.light)
                    Text("Auto").tag(AppearancePreference.system)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Appearance")
            }
            .padding(.vertical, 6)
        }
    }

    private func profileRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
        return layout {
            Text(title).fixedSize(horizontal: false, vertical: true)
            content()
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        }
    }

    private var maxHeartRatePlaceholder: String {
        let ageText = value(.age).trimmingCharacters(in: .whitespacesAndNewlines)
        let age = Int(ageText).flatMap { (10...95).contains($0) ? $0 : nil }
            ?? (ageText.isEmpty ? nil : appStore.preferences.profile.ageYears)
        guard let age else { return "Auto" }
        return "Auto (\(Int((208.0 - 0.7 * Double(age)).rounded())))"
    }

    private var physiologyProfileSection: some View {
        Section("Profile") {
            profileRow("Age") {
                HStack(spacing: RunLabSpacing.sm) {
                    TextField("Not set", text: binding(.age))
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .age)
                        .monospacedDigit()
                        .frame(minWidth: 64)
                        .accessibilityLabel("Age in years")
                    Stepper("Adjust age", value: ageStepperBinding, in: 10...95)
                        .labelsHidden()
                        .accessibilityValue(value(.age))
                }
            }
            profileRow("Max HR") {
                TextField(maxHeartRatePlaceholder, text: binding(.maximum))
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .maximum)
                    .monospacedDigit()
                    .accessibilityLabel("Custom maximum heart rate in beats per minute")
            }
            if edits[.maximum] == nil, let suggestion = appStore.observedMaxHeartRateSuggestion {
                observedMaxHRRow(suggestion)
            }
            if let error = parsedProfile.error ?? saveError {
                Text(error).font(.footnote).foregroundStyle(RunLabTheme.critical)
                if parsedProfile.error != nil {
                    Button("Reset") {
                        stepperSaveTask?.cancel()
                        stepperSaveTask = nil
                        edits.removeAll()
                    }
                    .disabled(isSaving)
                } else {
                    Button("Try Again") { saveProfile() }.disabled(isSaving)
                    Button("Close Without Saving") {
                        stepperSaveTask?.cancel()
                        stepperSaveTask = nil
                        edits.removeAll()
                        dismiss()
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private func observedMaxHRRow(_ suggestion: ObservedMaxHeartRateSuggestion) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Observed peak · \(suggestion.date.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: RunLabSpacing.sm)
                Text("\(suggestion.bpm) bpm")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(RunLabTheme.heartRate)
            }
            HStack(spacing: RunLabSpacing.md) {
                Button("Use \(suggestion.bpm) bpm") {
                    Task {
                        isSaving = true
                        defer { isSaving = false }
                        let ok = await appStore.acceptObservedMaxHeartRate(suggestion.bpm)
                        saveError = ok ? nil : "Profile changes weren’t saved."
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RunLabTheme.tint)
                .buttonStyle(.borderless)
                .disabled(isSaving || appStore.isDeletingAll)

                Button("Cancel") {
                    Task {
                        await appStore.dismissObservedMaxHeartRate(suggestion.bpm)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .buttonStyle(.borderless)
                .disabled(isSaving || appStore.isDeletingAll)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(RunLabTheme.tint.opacity(0.05))
        .accessibilityElement(children: .contain)
    }

    private var appleHealthSection: some View {
        Section("Apple Health") {
            LabeledContent("Last Sync") {
                if let lastSync = appStore.lastHealthSyncAt {
                    Text(lastSync.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Never")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if healthAvailable {
                Button {
                    Task { await appStore.syncHealthKit(forceFullRefresh: true) }
                } label: {
                    HStack {
                        Text("Sync Now")
                            .foregroundStyle(.primary)
                        Spacer()
                        if appStore.isSyncingHealth {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(appStore.isSyncingHealth)
                .accessibilityValue(appStore.isSyncingHealth ? "Syncing" : "")
            }

            #if canImport(UIKit)
            Button {
                onOpenHealth()
            } label: {
                Label {
                    Text("Open Apple Health")
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "heart.text.square")
                        .foregroundStyle(RunLabTheme.heartRate)
                }
            }
            #endif
        }
    }

    private var storageSection: some View {
        Section("Storage") {
            LabeledContent("Saved Workouts") {
                Text("\(appStore.storageSummary?.sessionCount ?? appStore.realSessions.count)")
                    .monospacedDigit()
            }
            if let bytes = appStore.storageSummary?.totalBytes {
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            if let count = appStore.storageSummary?.quarantineCount, count > 0 {
                LabeledContent("Quarantined", value: "\(count)")
                    .foregroundStyle(RunLabTheme.warning)
            }
            if appStore.hiddenHealthKitWorkoutCount > 0 {
                LabeledContent("Hidden Workouts") {
                    Text("\(appStore.hiddenHealthKitWorkoutCount)")
                        .monospacedDigit()
                }
                if healthAvailable {
                    Button {
                        Task {
                            do {
                                try await appStore.restoreHiddenHealthKitWorkouts()
                                deleteErrorMessage = nil
                            } catch {
                                deleteErrorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Label {
                                Text("Restore Hidden Workouts")
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "arrow.counterclockwise")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appStore.isRestoring {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(appStore.isSyncingHealth || appStore.isRestoring)
                    .accessibilityValue(appStore.isRestoring ? "Restoring" : "")
                }
            }

            Button(role: .destructive) {
                isShowingDeleteConfirmation = true
            } label: {
                Label("Delete All Saved Workouts", systemImage: "trash")
            }
            .disabled(isSaving || closeAfterSave || appStore.realSessions.isEmpty || appStore.isDeletingAll || appStore.isRestoring || appStore.isSyncingHealth)
        }
    }
}
