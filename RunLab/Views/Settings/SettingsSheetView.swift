import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

struct SettingsSheetView: View {
    @Bindable var appStore: RunLabAppStore

    @Environment(\.dismiss) private var dismiss

    @State private var ageText: String = ""
    @State private var customMaxHRText: String = ""
    @State private var restingHRText: String = ""
    @State private var treadmillLabelText: String = ""
    @State private var profileInitialized = false
    @State private var profileSavedBannerVisible = false

    @State private var exportItem: ExportFileItem?
    @State private var lastExportURL: URL?
    @State private var exportErrorMessage: String?

    @State private var isShowingDeleteConfirmation = false
    @State private var isShowingUnsavedProfileDialog = false
    @State private var isShowingOnboarding = false
    @State private var deleteErrorMessage: String?
    private let reportExporter = BMEReportExporter()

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

    private var demoModeBinding: Binding<Bool> {
        Binding(
            get: { appStore.isDemoMode },
            set: { newValue in
                Task { await appStore.toggleDemoMode(newValue) }
            }
        )
    }

    private var ageStepperBinding: Binding<Int> {
        Binding(
            get: {
                if let parsed = Int(ageText.trimmingCharacters(in: .whitespaces)),
                   (10...95).contains(parsed)
                {
                    return parsed
                }
                return appStore.preferences.profile.ageYears ?? 25
            },
            set: { newValue in
                ageText = String(newValue)
                profileSavedBannerVisible = false
            }
        )
    }

    private var parsedProfile: (profile: UserPhysiologyProfile?, error: String?) {
        let trimmedAge = ageText.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedAge: Int?
        if !trimmedAge.isEmpty {
            guard let age = Int(trimmedAge), (10...95).contains(age) else {
                return (nil, "Age must be a whole number between 10 and 95.")
            }
            parsedAge = age
        }

        let trimmedMaxHR = customMaxHRText.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedMaxHR: Double?
        if !trimmedMaxHR.isEmpty {
            guard let maxHR = Double(trimmedMaxHR), (130...230).contains(maxHR) else {
                return (nil, "Custom Max HR must be between 130 and 230 bpm.")
            }
            parsedMaxHR = maxHR
        }

        let trimmedRestingHR = restingHRText.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedRestingHR: Double?
        if !trimmedRestingHR.isEmpty {
            guard let resting = Double(trimmedRestingHR), (30...110).contains(resting) else {
                return (nil, "Resting HR must be between 30 and 110 bpm.")
            }
            parsedRestingHR = resting
        }

        let trimmedLabel = treadmillLabelText.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmedLabel.isEmpty ? nil : trimmedLabel

        let profile = UserPhysiologyProfile(
            ageYears: parsedAge,
            customMaxHeartRateBPM: parsedMaxHR,
            restingHeartRateBPM: parsedRestingHR,
            preferredTreadmillLabel: label
        )
        return (profile, nil)
    }

    private var hasUnsavedProfileChanges: Bool {
        guard let draft = parsedProfile.profile else { return true }
        return draft != appStore.preferences.profile
    }

    var body: some View {
        NavigationStack {
            Form {
                displayAndUnitsSection
                physiologyProfileSection
                appleHealthSection
                demoModeSection
                exportAndStorageSection
                methodologySection
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if hasUnsavedProfileChanges {
                            isShowingUnsavedProfileDialog = true
                        } else {
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if !profileInitialized {
                    loadProfileFields(from: appStore.preferences.profile)
                    profileInitialized = true
                }
            }
            .onDisappear {
                if exportItem == nil, let url = lastExportURL {
                    appStore.cleanupExportFile(at: url)
                    lastExportURL = nil
                }
            }
            .sheet(isPresented: $isShowingOnboarding) {
                OnboardingSheetView(appStore: appStore) {
                    isShowingOnboarding = false
                }
            }
            .confirmationDialog(
                "Unsaved Profile Changes",
                isPresented: $isShowingUnsavedProfileDialog,
                titleVisibility: .visible
            ) {
                if let validProfile = parsedProfile.profile {
                    Button("Save & Close") {
                        Task {
                            await appStore.updateProfile(validProfile)
                            dismiss()
                        }
                    }
                }
                Button("Discard Changes", role: .destructive) {
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let error = parsedProfile.error {
                    Text("Your profile edits contain an invalid value: \(error)")
                } else {
                    Text("You have unsaved changes to your local physiology profile.")
                }
            }
            .confirmationDialog(
                "Delete All Local Real Sessions?",
                isPresented: $isShowingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete All Local Real Sessions", role: .destructive) {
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
                Text("This permanently deletes all real workouts stored locally in RunLab. Your Apple Health data is untouched and will never be modified.")
            }
            .alert("CSV Export Failed", isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportErrorMessage ?? "Could not generate CSV export.")
            }
            .alert("Delete Failed", isPresented: Binding(
                get: { deleteErrorMessage != nil },
                set: { if !$0 { deleteErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteErrorMessage ?? "Could not delete local sessions.")
            }
            #if canImport(UIKit)
            .sheet(item: $exportItem, onDismiss: {
                if let url = lastExportURL {
                    appStore.cleanupExportFile(at: url)
                    lastExportURL = nil
                }
            }) { item in
                ActivityShareSheet(activityItems: [item.url])
            }
            #endif
        }
    }

    // MARK: - 1. Display & Units

    private var displayAndUnitsSection: some View {
        Section("Display & Units") {
            Picker("Units", selection: unitsBinding) {
                Text("Miles / mph").tag(UnitPreference.imperial)
                Text("Kilometers / km/h").tag(UnitPreference.metric)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Measurement units")

            Picker("Appearance", selection: appearanceBinding) {
                ForEach(AppearancePreference.allCases, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Appearance")
        }
    }

    // MARK: - 2. Physiology Profile (Local Only)

    private var physiologyProfileSection: some View {
        let evaluation = parsedProfile
        let resolved = evaluation.profile?.resolvedMaxHeartRate()

        return Section {
            LabeledContent("Age (years)") {
                HStack(spacing: RunLabSpacing.sm) {
                    TextField("Optional", text: $ageText)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(maxWidth: 72)
                        .onChange(of: ageText) { _, _ in
                            profileSavedBannerVisible = false
                        }
                        .accessibilityLabel("Age in years")

                    Stepper("Adjust age", value: ageStepperBinding, in: 10...95)
                        .labelsHidden()
                }
            }

            if let resolved {
                LabeledContent {
                    Text(String(format: "%.0f bpm", resolved.bpm))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                } label: {
                    Text("Resolved Max HR")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                Text(resolved.sourceDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if resolved.isTeen {
                    Label {
                        Text(
                            String(
                                format: "Under age 18: VO₂ max estimates are flagged as Exploratory (Dublin validation n=%d, MAE %.2f mL/kg/min).",
                                DublinBenchmarkReference.teenExploratoryEligibleTests,
                                DublinBenchmarkReference.teenExploratoryMAEMLKgMin
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RunLabTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(RunLabTheme.warning)
                            .accessibilityHidden(true)
                    }
                }
            }

            LabeledContent("Custom Max HR (bpm)") {
                TextField("Optional", text: $customMaxHRText)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(maxWidth: 96)
                    .onChange(of: customMaxHRText) { _, _ in
                        profileSavedBannerVisible = false
                    }
                    .accessibilityLabel("Custom maximum heart rate in beats per minute")
            }

            LabeledContent("Resting HR (bpm)") {
                TextField("Optional", text: $restingHRText)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(maxWidth: 96)
                    .onChange(of: restingHRText) { _, _ in
                        profileSavedBannerVisible = false
                    }
                    .accessibilityLabel("Resting heart rate in beats per minute")
            }

            LabeledContent("Treadmill Model") {
                TextField("e.g., BowFlex T6", text: $treadmillLabelText)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .onChange(of: treadmillLabelText) { _, _ in
                        profileSavedBannerVisible = false
                    }
                    .accessibilityLabel("Preferred treadmill model label")
            }

            if let error = evaluation.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.critical)
            }

            if profileSavedBannerVisible {
                Label("Profile saved locally", systemImage: "checkmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(RunLabTheme.positiveDelta)
            }

            Button {
                guard let profile = evaluation.profile else { return }
                Task {
                    await appStore.updateProfile(profile)
                    profileSavedBannerVisible = true
                }
            } label: {
                Text("Save Profile")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!hasUnsavedProfileChanges || evaluation.profile == nil)
        } header: {
            Text("Physiology Profile (Local Only)")
        } footer: {
            if appStore.isDemoMode && appStore.preferences.profile.resolvedMaxHeartRate() == nil {
                Text("Age enables Tanaka HRmax (208 − 0.7 × age) for submaximal VO₂ max and race anchor effort. Demo Mode uses an isolated age-17 synthetic profile until you save your own. Enter only a model label—never serial numbers or BLE addresses.")
            } else {
                Text("Stored strictly on this device. Age enables Tanaka HRmax (208 − 0.7 × age) unless overridden by Custom Max HR. Enter only a model label—never serial numbers or BLE addresses.")
            }
        }
    }

    // MARK: - 3. Apple Health (Read-Only)

    private var appleHealthSection: some View {
        Section {
            LabeledContent("Authorization Status") {
                Text(healthStatusLabel(appStore.healthAuthState))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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

            Button {
                Task {
                    if appStore.healthAuthState == .notRequested {
                        await appStore.requestHealthAccessAndSync()
                    } else {
                        await appStore.syncHealthKit(forceFullRefresh: false)
                    }
                }
            } label: {
                HStack {
                    Text(appStore.healthAuthState == .notRequested ? "Request Read Access" : "Sync Now")
                    Spacer()
                    if appStore.isSyncingHealth {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(
                appStore.isSyncingHealth ||
                appStore.healthAuthState == .notAvailableOnDevice ||
                appStore.isDemoMode
            )

            #if canImport(UIKit)
            Button("Open iOS Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            #endif
        } header: {
            Text("Apple Health (Read-Only)")
        } footer: {
            if appStore.isDemoMode {
                Text("Exit Demo Mode to sync real Apple Health workouts. RunLab never writes estimates or demo data to Apple Health; denied reads appear empty per Apple Health privacy. Path: Health app → Sharing → Apps → RunLab.")
            } else {
                Text("RunLab never writes estimates or demo data to Apple Health; denied reads appear empty per Apple Health privacy. Path: Health app → Sharing → Apps → RunLab.")
            }
        }
    }

    // MARK: - 4. Demo Mode

    private var demoModeSection: some View {
        Section {
            Toggle("Enable Demo Mode", isOn: demoModeBinding)

            if appStore.isDemoMode {
                Button("Reset Demo Dataset") {
                    appStore.resetDemoData()
                }
            }
        } header: {
            Text("Demo Mode (Isolated Synthetic Dataset)")
        } footer: {
            Text("14 realistic synthetic workouts kept strictly in memory — never saved to real storage or Apple Health.")
        }
    }

    // MARK: - 5. CSV Export & Local Storage

    private var exportAndStorageSection: some View {
        Section {
            #if canImport(UIKit)
            Button {
                prepareAndShareCSV()
            } label: {
                Label("Export Summary CSV", systemImage: "square.and.arrow.up")
            }
            .disabled(appStore.activeSessions.isEmpty)

            Button {
                prepareAndShareBMEReport()
            } label: {
                Label("Export BME Pilot Report (Markdown)", systemImage: "doc.richtext")
            }
            .disabled(appStore.activeSessions.isEmpty)
            #else
            if let item = exportItem {
                ShareLink(item: item.url) {
                    Label("Share Summary CSV", systemImage: "square.and.arrow.up")
                }
            } else {
                Button {
                    prepareAndShareCSV()
                } label: {
                    Label("Export Summary CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(appStore.activeSessions.isEmpty)
            }
            #endif

            if let storage = appStore.storageSummary {
                LabeledContent("Local Real Sessions") {
                    Text("\(storage.sessionCount)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Storage Size") {
                    Text(ByteCountFormatter.string(fromByteCount: storage.totalBytes, countStyle: .file))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Backup Status") {
                    Text(storage.excludedFromBackup ? "Excluded from iCloud Backup" : "Included in Backup")
                        .font(.subheadline)
                        .foregroundStyle(storage.excludedFromBackup ? RunLabTheme.positiveDelta : .secondary)
                }

                if storage.quarantineCount > 0 {
                    LabeledContent("Quarantined Files") {
                        Text("\(storage.quarantineCount)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }
            } else {
                LabeledContent("Local Real Sessions") {
                    Text("\(appStore.realSessions.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Button(role: .destructive) {
                isShowingDeleteConfirmation = true
            } label: {
                Label("Delete All Local Real Sessions", systemImage: "trash")
            }
            .disabled(appStore.realSessions.isEmpty)
        } header: {
            Text("CSV Export & Local Storage")
        } footer: {
            Text("Exported CSVs contain no names or hardware IDs, but your chosen destination such as iCloud Drive may sync. Deleting local real sessions never modifies Apple Health.")
        }
    }

    // MARK: - 6. Scientific Methodology

    private var methodologySection: some View {
        Section("Scientific Methodology") {
            NavigationLink {
                MethodologyView()
            } label: {
                Label("Methods, Citations & Limitations", systemImage: "doc.text.magnifyingglass")
            }

            Button {
                isShowingOnboarding = true
            } label: {
                Label("Show Quick Intro", systemImage: "hand.wave")
            }
        }
    }

    // MARK: - Helpers

    private func loadProfileFields(from profile: UserPhysiologyProfile) {
        ageText = profile.ageYears.map(String.init) ?? ""
        customMaxHRText = profile.customMaxHeartRateBPM.map { String(format: "%.0f", $0) } ?? ""
        restingHRText = profile.restingHeartRateBPM.map { String(format: "%.0f", $0) } ?? ""
        treadmillLabelText = profile.preferredTreadmillLabel ?? ""
    }

    private func healthStatusLabel(_ state: HealthAuthorizationState) -> String {
        switch state {
        case .notAvailableOnDevice: "Unavailable on device"
        case .notRequested: "Not requested"
        case .requested: "Access requested (read-only)"
        case .failed: "Authorization failed"
        }
    }

    private func prepareAndShareCSV() {
        do {
            if let existing = lastExportURL {
                appStore.cleanupExportFile(at: existing)
                lastExportURL = nil
            }
            let url = try appStore.exportAllSessionsCSVFile()
            lastExportURL = url
            exportItem = ExportFileItem(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func prepareAndShareBMEReport() {
        do {
            if let existing = lastExportURL {
                appStore.cleanupExportFile(at: existing)
                reportExporter.cleanup(at: existing)
                lastExportURL = nil
            }
            let markdown = reportExporter.generateMarkdownReport(
                sessions: appStore.activeSessions,
                analyses: appStore.analysisBySessionID,
                agreement: appStore.deviceAgreementSummary,
                vo2Max: appStore.longitudinalVO2Max,
                units: appStore.preferences.units,
                isDemo: appStore.isDemoMode
            )
            let url = try reportExporter.exportReportToTemporaryFile(
                markdown: markdown,
                isDemo: appStore.isDemoMode
            )
            lastExportURL = url
            exportItem = ExportFileItem(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }
}

private struct ExportFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

#if canImport(UIKit)
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
