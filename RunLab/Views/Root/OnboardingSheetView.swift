import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    @Bindable var appStore: RunLabAppStore
    let onFinish: () -> Void

    @FocusState private var isAgeFocused: Bool

    @State private var currentStep = 0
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

    private var appearanceBinding: Binding<AppearancePreference> {
        Binding(
            get: { appStore.preferences.appearance },
            set: { newValue in
                Task { await appStore.updateAppearance(newValue) }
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
            Group {
                switch currentStep {
                case 0: welcomeStep
                default: setupStep
                }
            }
            .disabled(isSubmitting)
            .background(RunLabTheme.canvasBackground)
            .navigationTitle(currentStep == 0 ? "" : "Setup")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if currentStep == 1 {
                    ToolbarItem(placement: .navigation) {
                        Button("Back", systemImage: "chevron.backward") { move(to: 0) }
                            .disabled(isSubmitting)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip") {
                        isAgeFocused = false
                        onFinish()
                    }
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

    private var welcomeStep: some View {
        ScrollView {
            VStack(spacing: RunLabSpacing.xxl) {
                VStack(spacing: RunLabSpacing.sm) {
                    Image(systemName: "figure.indoor.run")
                        .font(.largeTitle)
                        .imageScale(.large)
                        .foregroundStyle(RunLabTheme.tint)
                        .accessibilityHidden(true)
                    Text("RunLab")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Indoor treadmill analytics for Apple Watch.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.vertical, RunLabSpacing.xl)

                VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                    pillarRow(symbol: "dot.radiowaves.left.and.right", tint: RunLabTheme.speed,
                              title: "Bluetooth Treadmills", detail: "Read-only live speed and incline")
                    pillarRow(symbol: "heart.fill", tint: RunLabTheme.heartRate,
                              title: "Apple Health", detail: "Read-only Watch runs and heart rate")
                    pillarRow(symbol: "lock.shield", tint: RunLabTheme.tint,
                              title: "On-Device Only", detail: "No accounts, cloud, or coaching")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(RunLabSpacing.xl)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                move(to: 1)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(RunLabPrimaryButtonStyle())
            .accessibilityHint("Opens step 2 of 2.")
            .padding(RunLabSpacing.lg)
            .background(RunLabTheme.canvasBackground)
        }
    }

    private func pillarRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: RunLabSpacing.md) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 24, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var setupStep: some View {
        ScrollView {
            VStack(spacing: RunLabSpacing.xxl) {
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("Units").font(.headline)
                        Picker("Units", selection: unitsBinding) {
                            Text("Miles").tag(UnitPreference.imperial)
                            Text("Kilometers").tag(UnitPreference.metric)
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("Appearance").font(.headline)
                        Picker("Appearance", selection: appearanceBinding) {
                            Text("Dark").tag(AppearancePreference.dark)
                            Text("Light").tag(AppearancePreference.light)
                            Text("Auto").tag(AppearancePreference.system)
                        }
                        .pickerStyle(.segmented)
                    }
                    Divider()
                    ageField
                }
                .padding(RunLabSpacing.lg)
                .runLabSurface()

                VStack(spacing: RunLabSpacing.md) {
                    Button {
                        finish(.demo)
                    } label: {
                        Label("Try Demo Runs", systemImage: "testtube.2").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .accessibilityHint("Loads 14 sample runs.")

                    Button {
                        finish(.health)
                    } label: {
                        Label("Connect Apple Health", systemImage: "heart.text.square").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                    .disabled(appStore.healthAuthState == .notAvailableOnDevice)
                    .accessibilityHint("Requests read access to runs and heart rate.")

                    if appStore.healthAuthState == .notAvailableOnDevice {
                        Text("Apple Health is unavailable on this device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        finish(.empty)
                    } label: {
                        Text(appStore.realSessions.isEmpty ? "Start Empty" : "Use My Runs")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    if isSubmitting { ProgressView("Setting up…") }
                }
                .disabled(parsedAgeResult.error != nil)
            }
            .padding(RunLabSpacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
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
            } else if let age = parsedAgeResult.age,
                      let preview = UserPhysiologyProfile(ageYears: age).resolvedMaxHeartRate() {
                Text(String(format: "Est. max HR: %.0f bpm", preview.bpm))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if preview.isTeen {
                    Text("VO₂ max marked exploratory under 18.")
                        .font(.caption)
                        .foregroundStyle(RunLabTheme.warning)
                }
            }
        }
    }

    private func move(to step: Int) {
        isAgeFocused = false
        currentStep = step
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
