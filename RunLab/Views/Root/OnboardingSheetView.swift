import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    let needsWrites: Bool
    let onRequestFinished: () async -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 36
    @State private var isRequesting = false
    @State private var requestFailed = false

    private var buttonTitle: String {
        if requestFailed { return "Try Again" }
        return needsWrites ? "Open Health" : "Connect Apple Health"
    }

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
                        Text(needsWrites ? "Apple Health Access" : "RunLab")
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .accessibilityAddTraits(.isHeader)
                        Group {
                            if !healthService.isHealthDataAvailable {
                                Text("Apple Health is unavailable on this device.")
                            } else if needsWrites {
                                Text("In Health, go to your profile → Apps → RunLab. Turn on Workouts and Walking + Running Distance under Write.")
                            } else {
                                Text("Your Apple Watch runs, indoors and out.")
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    if requestFailed {
                        Text("Couldn’t open Apple Health.")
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
        .safeAreaInset(edge: .bottom) {
            if healthService.isHealthDataAvailable {
                Button {
                    if needsWrites {
                        RunLabTheme.openAppleHealth()
                        return
                    }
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
                        if isRequesting { ProgressView().tint(RunLabTheme.onTint) }
                        Text(buttonTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .disabled(isRequesting)
                .padding(RunLabSpacing.xl)
                .background(RunLabTheme.canvasBackground)
            }
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
    }
}
