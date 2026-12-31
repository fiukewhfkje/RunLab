import RunLabCore
import SwiftUI

struct SettingsSheetView: View {
    @Bindable var appStore: RunLabAppStore

    let localStore: LocalSessionStore
    let healthAvailable: Bool
    var onPreviewOnboarding: (() -> Void)? = nil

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

    private var syncVO2Binding: Binding<Bool> {
        Binding(
            get: { appStore.preferences.syncIndoorVO2ToHealth },
            set: { newValue in
                Task { await appStore.updateSyncIndoorVO2ToHealth(newValue) }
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
            if closeAfterSave { dismiss() }
            return
        }

        let submitted = edits
        isSaving = true
        Task {
            await appStore.updateProfile(profile)
            do {
                let saved = try await localStore.loadPreferences()
                guard saved.profile == profile else {
                    throw LocalStoreError.writeFailed("Profile changes weren’t saved.")
                }
                saveError = nil
                for (field, text) in submitted where edits[field] == text {
                    edits[field] = nil
                }
                isSaving = false
                if closeAfterSave || savePending { saveProfile() }
            } catch {
                isSaving = false
                closeAfterSave = false
                saveError = error.localizedDescription
            }
        }
    }

    private func discardAndClose() {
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
                #if DEBUG
                if let onPreviewOnboarding {
                    Section("Developer") {
                        Button(action: onPreviewOnboarding) {
                            Label {
                                Text("Preview Onboarding")
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "rectangle.on.rectangle")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(isSaving || !edits.isEmpty || saveError != nil)
                    }
                }
                #endif
            }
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
                }
            }
            .onChange(of: focusedField) { previous, _ in
                if previous != nil { saveProfile() }
            }
            .onSubmit { focusedField = nil }
            .interactiveDismissDisabled(isSaving || !edits.isEmpty || saveError != nil)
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
                Text("Removes workouts from RunLab only. Imported workouts stay hidden until restored in Storage. Apple Health is unchanged.")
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
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                Text("Units")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Units", selection: unitsBinding) {
                    Text("Miles").tag(UnitPreference.imperial)
                    Text("Kilometers").tag(UnitPreference.metric)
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

    private var appleHealthSection: some View {
        Section("Apple Health") {
            if healthAvailable {
                Toggle("Sync Indoor VO₂ to Health", isOn: syncVO2Binding)
                    .tint(.green)

                if appStore.preferences.syncIndoorVO2ToHealth || appStore.indoorVO2ExportStatus.isFailure {
                    vo2ExportStatusRow

                    if appStore.preferences.syncIndoorVO2ToHealth && appStore.indoorVO2ExportStatus.canRetry {
                        Button {
                            Task { await appStore.retryIndoorVO2Export() }
                        } label: {
                            Label {
                                Text("Retry VO₂ Export")
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(appStore.isExportingIndoorVO2)
                    }
                }
            }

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
                RunLabTheme.openAppleHealth()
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

    private var vo2ExportStatusRow: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            LabeledContent("VO₂ Export") {
                vo2ExportStatusValue
            }
            if let detail = vo2ExportDetail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(vo2ExportDetailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var vo2ExportStatusValue: some View {
        switch appStore.indoorVO2ExportStatus {
        case .idle:
            Text("Waiting")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .exporting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Exporting…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .disabled:
            Text("Off")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .demoMode:
            Text("Paused")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .healthDataUnavailable, .notSupported:
            Text("Unavailable")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .noEligibleSamples:
            Text("No eligible runs")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .saved(let count, _, _):
            Text("Saved \(count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(RunLabTheme.positiveDelta)
        case .upToDate:
            Text("Up to date")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .writePermissionNotDetermined:
            Text("Needs permission")
                .font(.subheadline)
                .foregroundStyle(RunLabTheme.warning)
        case .writePermissionDenied:
            Text("Permission off")
                .font(.subheadline)
                .foregroundStyle(RunLabTheme.warning)
        case .versionLimitReached:
            Text("Paused")
                .font(.subheadline)
                .foregroundStyle(RunLabTheme.critical)
        case .failed:
            Text("Failed")
                .font(.subheadline)
                .foregroundStyle(RunLabTheme.critical)
        }
    }

    private var vo2ExportDetailColor: Color {
        switch appStore.indoorVO2ExportStatus {
        case .failed, .versionLimitReached:
            RunLabTheme.critical
        case .writePermissionNotDetermined, .writePermissionDenied:
            RunLabTheme.warning
        default:
            .secondary
        }
    }

    private var vo2ExportDetail: String? {
        switch appStore.indoorVO2ExportStatus {
        case .demoMode:
            return "Real indoor VO₂ export is paused while Demo Mode is on."
        case .saved(let count, let skippedCount, let at):
            let time = at.formatted(date: .abbreviated, time: .shortened)
            if skippedCount > 0 {
                return "\(count) saved, \(skippedCount) already up to date · \(time)"
            }
            return "\(count == 1 ? "1 reading" : "\(count) readings") saved · \(time)"
        case .upToDate(let skippedCount, let at):
            let label = skippedCount == 1 ? "1 reading" : "\(skippedCount) readings"
            if let lastSaved = appStore.lastIndoorVO2ExportAt {
                return "\(label) checked · Last saved \(lastSaved.formatted(date: .abbreviated, time: .shortened))"
            }
            return "\(label) up to date · \(at.formatted(date: .abbreviated, time: .shortened))"
        case .writePermissionNotDetermined:
            return "Grant Cardio Fitness write access to export indoor VO₂ estimates."
        case .writePermissionDenied:
            return "Turn on Cardio Fitness write access in Apple Health, then retry."
        case .versionLimitReached:
            return "Sync version limit reached; new exports are paused."
        case .noEligibleSamples:
            if appStore.preferences.profile.resolvedMaxHeartRate() == nil {
                return "Set Age or Max HR in Profile to estimate indoor VO₂ Max."
            }
            return "Requires a qualifying indoor run with a VO₂ Max estimate."
        case .failed(let message, let at):
            return "\(message) · \(at.formatted(date: .abbreviated, time: .shortened))"
        case .idle, .exporting, .disabled, .healthDataUnavailable, .notSupported:
            return nil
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
                            if appStore.isSyncingHealth {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(appStore.isSyncingHealth)
                    .accessibilityValue(appStore.isSyncingHealth ? "Restoring" : "")
                }
            }

            Button(role: .destructive) {
                isShowingDeleteConfirmation = true
            } label: {
                Label("Delete All Saved Workouts", systemImage: "trash")
            }
            .disabled(appStore.realSessions.isEmpty)
        }
    }
}
