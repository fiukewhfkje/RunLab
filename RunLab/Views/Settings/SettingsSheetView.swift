import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

struct SettingsSheetView: View {
    @Bindable var appStore: RunLabAppStore

    let localStore: LocalSessionStore
    let healthAvailable: Bool
    var onPreviewOnboarding: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss

    private enum Field { case age, maximum, resting, treadmill }
    @FocusState private var focusedField: Field?

    @State private var edits: [Field: String] = [:]
    @State private var isSaving = false
    @State private var savePending = false
    @State private var closeAfterSave = false
    @State private var saveError: String?

    @State private var exportItem: ExportFileItem?
    @State private var lastExportURL: URL?
    @State private var exportErrorMessage: String?

    @State private var isShowingDeleteConfirmation = false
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

    private func value(_ field: Field) -> String {
        if let edit = edits[field] { return edit }
        let profile = appStore.preferences.profile
        switch field {
        case .age: return profile.ageYears.map(String.init) ?? ""
        case .maximum: return profile.customMaxHeartRateBPM.map { $0.formatted() } ?? ""
        case .resting: return profile.restingHeartRateBPM.map { $0.formatted() } ?? ""
        case .treadmill: return profile.preferredTreadmillLabel ?? ""
        }
    }

    private func binding(_ field: Field) -> Binding<String> {
        Binding(get: { value(field) }, set: { edits[field] = $0 })
    }

    private var ageStepperBinding: Binding<Int> {
        Binding(
            get: { Int(value(.age)) ?? 18 },
            set: { age in
                edits[.age] = Int(value(.age)) == nil ? "18" : String(age)
                saveProfile()
            }
        )
    }

    private var parsedProfile: (profile: UserPhysiologyProfile?, error: String?) {
        var profile = appStore.preferences.profile
        for (field, edit) in edits {
            let text = edit.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case .age:
                let age = Int(text)
                guard text.isEmpty || age.map({ (10...95).contains($0) }) == true else {
                    return (nil, "Age must be a whole number between 10 and 95.")
                }
                profile.ageYears = age
            case .maximum, .resting:
                let range = field == .maximum ? 130...230 : 30...110
                let bpm = Double(text.replacingOccurrences(of: ",", with: "."))
                let validRange = Double(range.lowerBound)...Double(range.upperBound)
                guard text.isEmpty || bpm.map(validRange.contains) == true else {
                    let label = field == .maximum ? "Custom Max HR" : "Resting HR"
                    return (nil, "\(label) must be between \(range.lowerBound) and \(range.upperBound) bpm.")
                }
                if field == .maximum {
                    profile.customMaxHeartRateBPM = bpm
                } else {
                    profile.restingHeartRateBPM = bpm
                }
            case .treadmill:
                profile.preferredTreadmillLabel = text.isEmpty ? nil : text
            }
        }
        return (profile, nil)
    }

    private func saveProfile(close: Bool = false) {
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
                    throw LocalStoreError.writeFailed("Profile changes weren’t saved. Try again.")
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

    var body: some View {
        NavigationStack {
            Form {
                displayAndUnitsSection
                physiologyProfileSection
                appleHealthSection
                exportAndStorageSection
                if let onPreviewOnboarding {
                    Section("Developer") {
                        Button("Preview Onboarding", action: onPreviewOnboarding)
                            .disabled(isSaving || !edits.isEmpty || saveError != nil)
                    }
                }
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        focusedField = nil
                        saveProfile(close: true)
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
                if !edits.isEmpty { saveProfile() }
                if exportItem == nil { cleanupLastExport() }
            }
            .confirmationDialog(
                "Delete All Saved Runs?",
                isPresented: $isShowingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete All Saved Runs", role: .destructive) {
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
                Text("This permanently deletes runs from RunLab only.")
            }
            .alert("Export Failed", isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportErrorMessage ?? "Could not export runs.")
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
                cleanupLastExport()
            }) { item in
                ActivityShareSheet(activityItems: [item.url])
            }
            #endif
        }
    }

    private var displayAndUnitsSection: some View {
        Section("Display & Units") {
            Picker("Units", selection: unitsBinding) {
                Text("Miles").tag(UnitPreference.imperial)
                Text("Kilometers").tag(UnitPreference.metric)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Measurement units")

            Picker("Appearance", selection: appearanceBinding) {
                Text("Dark").tag(AppearancePreference.dark)
                Text("Light").tag(AppearancePreference.light)
                Text("Auto").tag(AppearancePreference.system)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Appearance")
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

    private var physiologyProfileSection: some View {
        Section("Profile") {
            profileRow("Age (years)") {
                HStack {
                    TextField("—", text: binding(.age))
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .age)
                        .monospacedDigit()
                        .accessibilityLabel("Age in years")
                    Stepper("Adjust age", value: ageStepperBinding, in: 10...95)
                        .labelsHidden()
                        .accessibilityValue(value(.age))
                }
            }
            profileRow("Custom Max HR (bpm)") {
                TextField("—", text: binding(.maximum))
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .maximum)
                    .monospacedDigit()
                    .accessibilityLabel("Custom maximum heart rate in beats per minute")
            }
            profileRow("Resting HR (bpm)") {
                TextField("—", text: binding(.resting))
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .resting)
                    .monospacedDigit()
                    .accessibilityLabel("Resting heart rate in beats per minute")
            }
            profileRow("Treadmill Model") {
                TextField("Model only", text: binding(.treadmill))
                    .focused($focusedField, equals: .treadmill)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Preferred treadmill model label")
            }
            if let error = parsedProfile.error ?? saveError {
                Text(error).font(.footnote).foregroundStyle(RunLabTheme.critical)
                if parsedProfile.error != nil {
                    Button("Reset Fields") { edits.removeAll() }.disabled(isSaving)
                } else {
                    Button("Try Again") { saveProfile() }.disabled(isSaving)
                    Button("Close Without Saving") {
                        edits.removeAll()
                        dismiss()
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private var appleHealthSection: some View {
        Section {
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
                    Task { await appStore.syncHealthKit(forceFullRefresh: false) }
                } label: {
                    HStack {
                        Text("Sync Now")
                        Spacer()
                        if appStore.isSyncingHealth {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                    }
                }
                .disabled(appStore.isSyncingHealth)
            }

            #if canImport(UIKit)
            Button {
                RunLabTheme.openAppleHealth()
            } label: {
                Label("Open Apple Health", systemImage: "heart.text.square")
            }
            #endif
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Manage access in Apple Health.")
        }
    }

    private var exportAndStorageSection: some View {
        Section {
            #if canImport(UIKit)
            Button {
                prepareAndShareCSV()
            } label: {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }
            .disabled(appStore.realSessions.isEmpty)

            Button {
                prepareAndShareBMEReport()
            } label: {
                Label("Export Report", systemImage: "doc.richtext")
            }
            .disabled(appStore.realSessions.isEmpty)
            #else
            if let item = exportItem {
                ShareLink(item: item.url) {
                    Label("Share Summary CSV", systemImage: "square.and.arrow.up")
                }
            } else {
                Button {
                    prepareAndShareCSV()
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(appStore.realSessions.isEmpty)
            }
            #endif

            LabeledContent("Saved Runs") {
                Text("\(appStore.storageSummary?.sessionCount ?? appStore.realSessions.count)")
                    .monospacedDigit()
            }
            if let bytes = appStore.storageSummary?.totalBytes {
                LabeledContent("Storage", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            if let count = appStore.storageSummary?.quarantineCount, count > 0 {
                LabeledContent("Quarantined Files", value: "\(count)")
                    .foregroundStyle(RunLabTheme.warning)
            }

            Button(role: .destructive) {
                isShowingDeleteConfirmation = true
            } label: {
                Label("Delete All Saved Runs", systemImage: "trash")
            }
            .disabled(appStore.realSessions.isEmpty)
        } header: {
            Text("Exports & Storage")
        }
    }

    private func cleanupLastExport() {
        guard let url = lastExportURL else { return }
        appStore.cleanupExportFile(at: url)
        reportExporter.cleanup(at: url)
        lastExportURL = nil
    }

    private func prepareAndShareCSV() {
        do {
            cleanupLastExport()
            let url = try appStore.exportAllSessionsCSVFile()
            lastExportURL = url
            exportItem = ExportFileItem(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func prepareAndShareBMEReport() {
        do {
            cleanupLastExport()
            let markdown = reportExporter.generateMarkdownReport(
                sessions: appStore.realSessions,
                analyses: appStore.analysisBySessionID,
                agreement: appStore.deviceAgreementSummary,
                vo2Max: appStore.longitudinalVO2Max,
                units: appStore.preferences.units,
                isDemo: false
            )
            let url = try reportExporter.exportReportToTemporaryFile(
                markdown: markdown,
                isDemo: false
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
