import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    var isPreview = false
    let onAuthorized: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 36
    @State private var isRequesting = false
    @State private var requestFailed = false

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
