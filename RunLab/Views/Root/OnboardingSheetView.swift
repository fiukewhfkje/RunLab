import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    var isPreview = false
    let onAuthorized: () -> Void

    @State private var isRequesting = false
    @State private var requestFailed = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: RunLabSpacing.lg) {
                    Image(systemName: "figure.run")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(width: 72, height: 72)
                        .background(RunLabTheme.tint.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(spacing: RunLabSpacing.sm) {
                        Text("RunLab")
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .accessibilityAddTraits(.isHeader)
                        Text("Indoor treadmill analytics for Apple Watch.")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                        Label("Indoor Workouts", systemImage: "applewatch")
                        Label("Heart Rate Telemetry", systemImage: "heart.fill")
                        Label("100% Private on iPhone", systemImage: "lock.fill")
                    }
                    .font(.headline.bold())
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.primary, RunLabTheme.tint)
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, RunLabSpacing.xxl)
                    if requestFailed {
                        Text("Couldn't open Apple Health permissions. Try again or check Screen Time / Health restrictions.")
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
                    .frame(minHeight: 44)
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
                    switch try? await healthService.requestReadAuthorization() {
                    case .requested, .notAvailableOnDevice:
                        onAuthorized()
                    default:
                        requestFailed = true
                    }
                }
            } label: {
                HStack {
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
    }
}
