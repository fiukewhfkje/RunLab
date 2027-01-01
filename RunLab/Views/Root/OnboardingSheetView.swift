import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    let onSkipRead: () -> Void
    let onRequestFinished: () async -> Void

    @State private var isRequesting = false
    @State private var requestFailed = false

    private var buttonTitle: String {
        if isRequesting { return "Opening Apple Health…" }
        return requestFailed ? "Try Again" : "Connect Apple Health"
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: RunLabSpacing.xl) {
                    VStack(spacing: RunLabSpacing.lg) {
                        Image(systemName: healthService.isHealthDataAvailable ? "figure.run" : "heart.slash")
                            .font(.largeTitle.weight(.semibold))
                            .foregroundStyle(healthService.isHealthDataAvailable ? RunLabTheme.tint : RunLabTheme.warning)
                            .padding(18)
                            .background(
                                (healthService.isHealthDataAvailable ? RunLabTheme.tint : RunLabTheme.warning).opacity(0.14),
                                in: Circle()
                            )
                            .accessibilityHidden(true)

                        VStack(spacing: RunLabSpacing.sm) {
                            Text("RunLab")
                                .font(.largeTitle.bold())
                                .fontDesign(.rounded)
                                .accessibilityAddTraits(.isHeader)

                            Group {
                                if !healthService.isHealthDataAvailable {
                                    Text("Apple Health is unavailable on this device.")
                                } else {
                                    Text("Your Apple Watch runs, indoors and out.")
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                    }

                    if healthService.isHealthDataAvailable {
                        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                            permissionRow(
                                symbol: "heart.text.square",
                                tint: RunLabTheme.heartRate,
                                title: "Read workouts & metrics",
                                detail: "Heart rate, distance, pace, steps, and cardio fitness."
                            )
                            permissionRow(
                                symbol: "square.and.pencil",
                                tint: RunLabTheme.speed,
                                title: "Save manual entries",
                                detail: "RunLab asks for write access when you first save a manual workout."
                            )
                        }
                        .padding(RunLabSpacing.lg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .runLabSurface()
                    }

                    if requestFailed {
                        Label {
                            Text("Apple Health wasn’t connected. You can try again later in Settings.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .font(.callout)
                        .foregroundStyle(RunLabTheme.warning)
                        .multilineTextAlignment(.center)
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: 440)
                .padding(RunLabSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            if healthService.isHealthDataAvailable {
                VStack(spacing: RunLabSpacing.sm) {
                    Button {
                        isRequesting = true
                        Task {
                            defer { isRequesting = false }
                            switch try? await healthService.requestReadAuthorization() {
                            case .requested, .notAvailableOnDevice:
                                requestFailed = false
                                await onRequestFinished()
                            default:
                                requestFailed = true
                            }
                        }
                    } label: {
                        HStack(spacing: RunLabSpacing.sm) {
                            if isRequesting {
                                ProgressView()
                                    .tint(RunLabTheme.onTint)
                                    .accessibilityHidden(true)
                            }
                            Text(buttonTitle)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(isRequesting)
                    .accessibilityHint("Opens Apple Health to choose what RunLab can read.")
                    .accessibilityValue(isRequesting ? "Opening Apple Health" : "")
                    if requestFailed {
                        Button("Continue Without Importing", action: onSkipRead)
                            .disabled(isRequesting)
                            .frame(minHeight: 44)
                    }
                }
                .padding(RunLabSpacing.xl)
                .background(RunLabTheme.canvasBackground)
            }
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
    }

    private func permissionRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: RunLabSpacing.md) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
