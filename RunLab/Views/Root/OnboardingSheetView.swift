import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    var isPreview = false
    let onAuthorized: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 36
    @State private var isRequesting = false
    @State private var requestFailed = false
    @State private var showingSimulatedHealthPrompt = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: RunLabSpacing.lg) {
                    Image(systemName: "figure.run")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(width: 72, height: 72)
                        .background(RunLabTheme.tint.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(spacing: RunLabSpacing.sm) {
                        Text("RunLab")
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .accessibilityAddTraits(.isHeader)
                        Text("Treadmill analytics for Apple Watch.")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                        featureRow("Indoor Runs", systemImage: "applewatch")
                        featureRow("Heart Rate & VO₂ Max", systemImage: "heart.fill")
                        featureRow("Syncs with Apple Health", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .padding(.vertical, RunLabSpacing.xl)
                    if requestFailed {
                        Text("Couldn't open Apple Health. Try again or check Health permissions.")
                            .font(.callout)
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(RunLabSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isPreview {
                Button("Close", action: onAuthorized)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, RunLabSpacing.xl)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(RunLabTheme.canvasBackground)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                isRequesting = true
                Task {
                    defer { isRequesting = false }
                    if isPreview {
                        let status = await healthService.authorizationPromptStatus()
                        if status == .shouldRequest {
                            if case .requested = try? await healthService.requestReadAuthorization() {
                                onAuthorized()
                            } else {
                                requestFailed = true
                            }
                        } else {
                            // iOS permanently suppresses re-prompting for already-requested HealthKit types,
                            // so show an interactive replica of the exact Apple Health permission modal.
                            showingSimulatedHealthPrompt = true
                        }
                        return
                    }
                    switch try? await healthService.requestReadAuthorization() {
                    case .requested, .notAvailableOnDevice:
                        onAuthorized()
                    default:
                        requestFailed = true
                    }
                }
            } label: {
                HStack(spacing: RunLabSpacing.sm) {
                    if isRequesting { ProgressView().tint(RunLabTheme.onTint) }
                    Text(requestFailed ? "Try Again" : "Connect Apple Health")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(RunLabPrimaryButtonStyle())
            .disabled(isRequesting)
            .padding(RunLabSpacing.xl)
            .background(RunLabTheme.canvasBackground)
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
        .sheet(isPresented: $showingSimulatedHealthPrompt) {
            HealthAccessPreviewSheet {
                showingSimulatedHealthPrompt = false
                onAuthorized()
            }
        }
    }

    private func featureRow(_ title: String, systemImage: String) -> some View {
        HStack(spacing: RunLabSpacing.md) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(RunLabTheme.tint)
                .frame(width: 28, alignment: .center)
                .accessibilityHidden(true)

            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
        }
    }
}

/// Interactive preview replicating Apple's system Health Access permission sheet
/// with the exact HealthKit write/read types and Info.plist copy RunLab requests.
private struct HealthAccessPreviewSheet: View {
    let onFinish: () -> Void

    private static let writeTypes = [
        "Cardio Fitness"
    ]

    private static let readTypes = [
        "Active Energy",
        "Cardio Fitness",
        "Cardio Recovery",
        "Date of Birth",
        "Heart Rate",
        "Resting Energy",
        "Resting Heart Rate",
        "Running Ground Contact Time",
        "Running Speed",
        "Running Stride Length",
        "Steps",
        "Walking + Running Distance",
        "Workouts"
    ]

    @State private var writeEnabled: [String: Bool] = Dictionary(
        uniqueKeysWithValues: writeTypes.map { ($0, false) }
    )
    @State private var readEnabled: [String: Bool] = Dictionary(
        uniqueKeysWithValues: readTypes.map { ($0, false) }
    )

    private var allTurnedOn: Bool {
        Self.writeTypes.allSatisfy { writeEnabled[$0] == true }
            && Self.readTypes.allSatisfy { readEnabled[$0] == true }
    }

    private var anyTurnedOn: Bool {
        Self.writeTypes.contains { writeEnabled[$0] == true }
            || Self.readTypes.contains { readEnabled[$0] == true }
    }

    private var turnOnAllBinding: Binding<Bool> {
        Binding(
            get: { allTurnedOn },
            set: { enabled in
                for key in Self.writeTypes { writeEnabled[key] = enabled }
                for key in Self.readTypes { readEnabled[key] = enabled }
            }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: RunLabSpacing.sm) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 56, height: 56)
                                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                            Image(systemName: "heart.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(Color(red: 1.0, green: 0.18, blue: 0.33))
                                .offset(x: 8, y: -7)
                        }
                        .accessibilityHidden(true)

                        Text("Health Access")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)

                        Text("“RunLab” would like to access and update your Health data.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, RunLabSpacing.sm)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Toggle("Turn On All", isOn: turnOnAllBinding)
                        .tint(.green)
                }

                Section {
                    ForEach(Self.writeTypes, id: \.self) { name in
                        Toggle(name, isOn: Binding(
                            get: { writeEnabled[name] ?? false },
                            set: { writeEnabled[name] = $0 }
                        ))
                        .tint(.green)
                    }
                } header: {
                    Text("Allow “RunLab” to Write")
                } footer: {
                    Text("RunLab saves your indoor running VO2 max estimates to Apple Health Cardio Fitness when enabled.")
                }

                Section {
                    ForEach(Self.readTypes, id: \.self) { name in
                        Toggle(name, isOn: Binding(
                            get: { readEnabled[name] ?? false },
                            set: { readEnabled[name] = $0 }
                        ))
                        .tint(.green)
                    }
                } header: {
                    Text("Allow “RunLab” to Read")
                } footer: {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        Text("RunLab reads your indoor runs, heart rate, cardio recovery, active and resting energy, distance, steps, running metrics, date of birth, and cardio fitness to analyze workouts on this iPhone.")
                        Text("Preview only. Changes here do not affect your Health permissions.")
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Don't Allow", action: onFinish)
                        .foregroundStyle(.blue)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Allow", action: onFinish)
                        .fontWeight(.semibold)
                        .foregroundStyle(anyTurnedOn ? .blue : .secondary)
                        .disabled(!anyTurnedOn)
                }
            }
        }
        .tint(.blue)
    }
}
