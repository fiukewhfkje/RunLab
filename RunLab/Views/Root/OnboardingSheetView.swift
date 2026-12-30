import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    @Bindable var appStore: RunLabAppStore
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentStep = 0
    @State private var ageText = ""
    @State private var ageInitialized = false
    @State private var isSubmitting = false

    private let totalSteps = 3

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
            return (nil, "Enter a whole number between 10 and 95, or leave blank.")
        }
        return (age, nil)
    }

    private var resolvedAgePreview: (bpm: Double, sourceDescription: String, isTeen: Bool)? {
        guard let age = parsedAgeResult.age else { return nil }
        return UserPhysiologyProfile(ageYears: age).resolvedMaxHeartRate()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                stepContent
                Divider()
                bottomControls
            }
            .background(RunLabTheme.canvasBackground)
            .navigationTitle(stepTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip") {
                        onFinish()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .disabled(isSubmitting)
                    .accessibilityLabel("Skip onboarding")
                    .accessibilityHint("Closes setup and goes straight to RunLab.")
                }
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

    private var stepTitle: String {
        switch currentStep {
        case 0: "Welcome"
        case 1: "Quick Setup"
        default: "Start Exploring"
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        #if os(iOS)
        TabView(selection: $currentStep) {
            welcomeStep.tag(0)
            quickSetupStep.tag(1)
            startExploringStep.tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        #else
        Group {
            switch currentStep {
            case 0: welcomeStep
            case 1: quickSetupStep
            default: startExploringStep
            }
        }
        #endif
    }

    // MARK: - Step 1: Built for Indoor Runners

    private var welcomeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    Image(systemName: "figure.indoor.run")
                        .font(.largeTitle)
                        .foregroundStyle(RunLabTheme.tint)
                        .accessibilityHidden(true)

                    Text("Built for Indoor Runners")
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Compare Apple Watch and treadmill telemetry honestly without accounts, cloud sync, or coaching bloat.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 0) {
                    pillarRow(
                        symbol: "dot.radiowaves.left.and.right",
                        tint: RunLabTheme.speed,
                        title: "Read-Only Apple Health & FTMS",
                        detail: "Reads indoor workouts from Apple Health and live FTMS treadmill telemetry over Bluetooth. RunLab never writes to Apple Health or controls your belt."
                    )
                    Divider()
                        .padding(.vertical, RunLabSpacing.md)
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        pillarRow(
                            symbol: "checkmark.shield",
                            tint: RunLabTheme.positiveDelta,
                            title: "Honest Provenance Badges",
                            detail: "Every metric tags its source and flags missing incline, dropouts, or experimental models instead of guessing."
                        )
                        HStack(spacing: RunLabSpacing.xs) {
                            ProvenanceBadge(provenance: .watchMeasured, compact: true)
                            ProvenanceBadge(provenance: .treadmillMeasured, compact: true)
                            ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
                        }
                        .padding(.leading, RunLabSpacing.xxl)
                    }
                    Divider()
                        .padding(.vertical, RunLabSpacing.md)
                    pillarRow(
                        symbol: "lock.shield",
                        tint: RunLabTheme.vo2,
                        title: "100% Local On-Device Storage",
                        detail: "All sessions and exports stay on your iPhone, excluded from iCloud Backup—zero accounts, zero tracking, zero uploads."
                    )
                }
                .padding(RunLabSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .runLabSurface()
            }
            .padding(RunLabSpacing.lg)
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

    // MARK: - Step 2: Quick Setup

    private var quickSetupStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    Text("Quick Setup")
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Choose how measurements display. Everything stays local and can be changed anytime in Settings.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("Units")
                            .font(.subheadline.weight(.semibold))
                        Picker("Units", selection: unitsBinding) {
                            Text("Miles / mph").tag(UnitPreference.imperial)
                            Text("Kilometers / km/h").tag(UnitPreference.metric)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel("Measurement units")
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("Appearance")
                            .font(.subheadline.weight(.semibold))
                        Picker("Appearance", selection: appearanceBinding) {
                            ForEach(AppearancePreference.allCases, id: \.self) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel("App appearance")
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        HStack {
                            Text("Age (Optional)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            TextField("Optional", text: $ageText)
                                #if os(iOS)
                                .keyboardType(.numberPad)
                                #endif
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(maxWidth: 96, minHeight: 44)
                                .accessibilityLabel("Age in years, optional")
                                .accessibilityHint("Used locally for Tanaka estimated maximum heart rate.")
                        }

                        if let error = parsedAgeResult.error {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(RunLabTheme.critical)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let preview = resolvedAgePreview {
                            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                                LabeledContent {
                                    Text(String(format: "%.0f bpm", preview.bpm))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                } label: {
                                    Text("Estimated Tanaka HRmax")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)

                                Text("208 − 0.7 × age. Stored strictly on this device.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if preview.isTeen {
                                    Label {
                                        Text(
                                            String(
                                                format: "Under age 18: VO₂ max estimates are flagged Exploratory (Dublin validation n=%d, MAE %.2f mL/kg/min).",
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
                                    .padding(.top, RunLabSpacing.xs)
                                }
                            }
                        } else {
                            Text("Optional. Enables Tanaka HRmax (208 − 0.7 × age) for submaximal VO₂ max and effort gating. Leave blank if you prefer.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(RunLabSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .runLabSurface()
            }
            .padding(RunLabSpacing.lg)
        }
    }

    // MARK: - Step 3: Start Exploring

    private var startExploringStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.largeTitle)
                        .foregroundStyle(RunLabTheme.tint)
                        .accessibilityHidden(true)

                    Text("Start Exploring")
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Pick how you want to begin. You can switch Demo Mode on or off and connect your treadmill at any time.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: RunLabSpacing.md) {
                    Button {
                        finishWithDemoMode()
                    } label: {
                        Label("Explore 14-Run Demo Mode", systemImage: "testtube.2")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(isSubmitting)
                    .accessibilityHint("Loads 14 isolated synthetic runs in memory without modifying real storage or Apple Health.")

                    Button {
                        finishWithHealthAccess()
                    } label: {
                        Label("Request Read-Only Apple Health Access", systemImage: "heart.text.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                    .disabled(isSubmitting)
                    .accessibilityHint("Prompts for read-only indoor running and heart rate permissions from Apple Health.")

                    Button {
                        finishEmpty()
                    } label: {
                        Text("Start Empty (Connect Treadmill Later)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isSubmitting)
                    .accessibilityHint("Closes onboarding with an empty library so you can connect via Bluetooth or log manually later.")
                }

                if appStore.healthAuthState == .notAvailableOnDevice {
                    Label("Apple Health is unavailable on this device. You can still use Demo Mode, Bluetooth FTMS capture, or manual console logs.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isSubmitting {
                    HStack(spacing: RunLabSpacing.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Setting up RunLab…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(RunLabSpacing.lg)
        }
    }

    // MARK: - Bottom Step Controls

    private var bottomControls: some View {
        VStack(spacing: RunLabSpacing.md) {
            HStack(spacing: RunLabSpacing.sm) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    Capsule()
                        .fill(index == currentStep ? RunLabTheme.tint : Color.secondary.opacity(0.3))
                        .frame(width: index == currentStep ? 24 : 8, height: 8)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Onboarding progress")
            .accessibilityValue("Step \(currentStep + 1) of \(totalSteps)")

            if currentStep < totalSteps - 1 {
                HStack(spacing: RunLabSpacing.md) {
                    if currentStep > 0 {
                        Button("Back") {
                            move(to: currentStep - 1)
                        }
                        .buttonStyle(RunLabSecondaryButtonStyle())
                        .accessibilityHint("Returns to the previous onboarding step.")
                    }

                    Button("Continue") {
                        move(to: currentStep + 1)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .disabled(currentStep == 1 && parsedAgeResult.error != nil)
                    .accessibilityHint("Advances to step \(currentStep + 2) of \(totalSteps).")
                }
            } else {
                Button("Back") {
                    move(to: currentStep - 1)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
                .frame(maxWidth: .infinity)
                .disabled(isSubmitting)
                .accessibilityHint("Returns to quick setup.")
            }
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .background(RunLabTheme.canvasBackground)
    }

    // MARK: - Navigation & Actions

    private func move(to step: Int) {
        let clamped = max(0, min(totalSteps - 1, step))
        if reduceMotion {
            currentStep = clamped
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                currentStep = clamped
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

    private func finishWithDemoMode() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task {
            await persistAgeIfProvided()
            await appStore.toggleDemoMode(true)
            isSubmitting = false
            onFinish()
        }
    }

    private func finishWithHealthAccess() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task {
            await persistAgeIfProvided()
            await appStore.requestHealthAccessAndSync()
            isSubmitting = false
            onFinish()
        }
    }

    private func finishEmpty() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task {
            await persistAgeIfProvided()
            isSubmitting = false
            onFinish()
        }
    }
}
