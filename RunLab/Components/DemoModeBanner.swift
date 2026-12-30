import SwiftUI

struct DemoModeBanner: View {
    let isDemoModeEnabled: Bool
    let onExitDemo: () -> Void

    init(
        isDemoModeEnabled: Bool,
        onExitDemo: @escaping () -> Void
    ) {
        self.isDemoModeEnabled = isDemoModeEnabled
        self.onExitDemo = onExitDemo
    }

    var body: some View {
        if isDemoModeEnabled {
            HStack(spacing: RunLabSpacing.sm) {
                Label("Demo Mode", systemImage: "testtube.2")
                    .accessibilityLabel("Demo Mode, synthetic runs")
                Spacer(minLength: 0)
                Button(action: onExitDemo) {
                    Text("Exit")
                        .fontWeight(.semibold)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit Demo Mode")
                .accessibilityHint("Shows your own workouts.")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(RunLabTheme.warning)
            .padding(.leading, RunLabSpacing.md)
            .padding(.trailing, RunLabSpacing.xs)
            .background(RunLabTheme.demoBannerBackground, in: RoundedRectangle(cornerRadius: RunLabRadius.compact))
        }
    }
}
