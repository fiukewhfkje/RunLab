import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    @Bindable var appStore: RunLabAppStore
    let onFinish: () -> Void

    @FocusState private var isAgeFocused: Bool

    @State private var ageText = ""
    @State private var ageInitialized = false
    @State private var isSubmitting = false

    private enum Start { case demo, health, empty }

    private var unitsBinding: Binding<UnitPreference> {
        Binding(
            get: { appStore.preferences.units },
            set: { newValue in
                Task { await appStore.updateUnits(newValue) }
            }
        )
    }

    private var parsedAgeResult: (age: Int?, error: String?) {
        let trimmed = ageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        guard let age = Int(trimmed), (10...95).contains(age) else {
            return (nil, "Enter an age from 10 to 95.")
        }
        return (age, nil)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: RunLabSpacing.xxl) {
                        VStack(spacing: RunLabSpacing.sm) {
                            Image(systemName: "figure.run")
                                .font(.largeTitle)
                                .imageScale(.large)
                                .foregroundStyle(RunLabTheme.tint)
                                .accessibilityHidden(true)
                            Text("RunLab")
                                .font(.largeTitle.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("Treadmill analytics for Apple Watch.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, RunLabSpacing.xl)

                        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                            Text("Units").font(.headline)
                            Picker("Units", selection: unitsBinding) {
                                Text("Miles").tag(UnitPreference.imperial)
                                Text("Kilometers").tag(UnitPreference.metric)
                            }
                            .pickerStyle(.segmented)
                            Divider()
                            ageField
                        }
                        .padding(RunLabSpacing.lg)
                        .runLabSurface()

                        Spacer(minLength: 0)
                        startActions
                    }
                    .padding(RunLabSpacing.lg)
                    .frame(minHeight: viewport.size.height)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(isSubmitting)
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") {
                        isAgeFocused = false
                        onFinish()
                    }
                    .foregroundStyle(.secondary)
                    .disabled(isSubmitting)
                    .accessibilityLabel("Skip onboarding")
                }
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isAgeFocused = false }
                }
                #endif
            }
            .onAppear {
                if !ageInitialized {
                    ageText = appStore.preferences.profile.ageYears.map(String.init) ?? ""
                    ageInitialized = true
                }
            }
        }
        .interactiveDismissDisabled(isSubmitting)
    }

    private var startActions: some View {
        VStack(spacing: RunLabSpacing.sm) {
            if appStore.healthAuthState == .notAvailableOnDevice {
                demoButton.buttonStyle(RunLabPrimaryButtonStyle())
            } else {
                Button {
                    finish(.health)
                } label: {
                    Text("Connect Apple Health").frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .accessibilityHint("Requests read access to runs and heart rate.")
                demoButton.buttonStyle(RunLabSecondaryButtonStyle())
            }

            Button(appStore.realSessions.isEmpty ? "Start Empty" : "Use My Runs") {
                finish(.empty)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)

            if isSubmitting { ProgressView() }
        }
        .disabled(parsedAgeResult.error != nil)
    }

    private var demoButton: some View {
        Button {
            finish(.demo)
        } label: {
            Text("Try Demo Runs").frame(maxWidth: .infinity)
        }
    }

    private var ageField: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            LabeledContent("Age (Optional)") {
                TextField("Years", text: $ageText)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .focused($isAgeFocused)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(maxWidth: 96, minHeight: 44)
                    .accessibilityLabel("Age in years, optional")
                    .accessibilityHint("Used to estimate maximum heart rate.")
            }
            if let error = parsedAgeResult.error {
                Text(error).font(.caption).foregroundStyle(RunLabTheme.critical)
            } else if let age = parsedAgeResult.age, age < 18 {
                Text("Exploratory VO₂ under 18")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func persistAgeIfProvided() async {
        guard parsedAgeResult.error == nil else { return }
        guard parsedAgeResult.age != appStore.preferences.profile.ageYears else { return }
        var updated = appStore.preferences.profile
        updated.ageYears = parsedAgeResult.age
        await appStore.updateProfile(updated)
    }

    private func finish(_ start: Start) {
        isAgeFocused = false
        guard !isSubmitting, parsedAgeResult.error == nil else { return }
        isSubmitting = true
        Task {
            await persistAgeIfProvided()
            if appStore.isDemoMode != (start == .demo) {
                await appStore.toggleDemoMode(start == .demo)
            }
            if start == .health {
                await appStore.requestHealthAccessAndSync()
            }
            isSubmitting = false
            onFinish()
        }
    }
}
