import SwiftUI

struct DemoModeBanner: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            let shape = RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        bannerMessage
                        exitButton
                    }
                } else {
                    HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                        bannerMessage
                        Spacer(minLength: RunLabSpacing.xs)
                        exitButton
                    }
                }
            }
            .padding(.leading, RunLabSpacing.md)
            .padding(.trailing, RunLabSpacing.xs)
            .padding(.vertical, RunLabSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(RunLabTheme.demoBannerBackground, in: shape)
            .overlay {
                shape.strokeBorder(RunLabTheme.warning.opacity(0.35), lineWidth: 1)
            }
        }
    }

    private var bannerMessage: some View {
        HStack(alignment: .center, spacing: RunLabSpacing.sm) {
            Image(systemName: "testtube.2")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(RunLabTheme.warning)
                .accessibilityHidden(true)

            Text("Demo Mode — Synthetic Data (Isolated from Apple Health)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var exitButton: some View {
        Button(action: onExitDemo) {
            Text("Exit Demo")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(RunLabTheme.warning)
                .padding(.horizontal, RunLabSpacing.sm)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Turns off demo mode and shows your local workouts.")
    }
}
