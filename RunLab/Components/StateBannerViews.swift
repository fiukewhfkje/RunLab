import RunLabCore
import SwiftUI

enum SyncBannerTone: Sendable, Equatable {
    case info
    case syncing
    case warning
    case error
    case success

    var symbolName: String {
        switch self {
        case .info: "info.circle"
        case .syncing: "arrow.triangle.2.circlepath"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.octagon"
        case .success: "checkmark.circle"
        }
    }

    var tintColor: Color {
        switch self {
        case .info: RunLabTheme.speed
        case .syncing: RunLabTheme.tint
        case .warning: RunLabTheme.warning
        case .error: RunLabTheme.critical
        case .success: RunLabTheme.positiveDelta
        }
    }
}

struct SyncStatusBanner: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let tone: SyncBannerTone
    let message: String
    let detail: String?
    let actionTitle: String?
    let action: (() -> Void)?
    let onDismiss: (() -> Void)?

    init(
        tone: SyncBannerTone,
        message: String,
        detail: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.tone = tone
        self.message = message
        self.detail = detail
        self.actionTitle = actionTitle
        self.action = action
        self.onDismiss = onDismiss
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)

        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                leadingIndicator
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(message)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss notice")
                    .padding(.trailing, -RunLabSpacing.sm)
                    .padding(.top, -RunLabSpacing.sm)
                }
            }

            if let actionTitle, let action {
                let button = Button(action: action) {
                    Text(actionTitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(tone.tintColor)
                        .padding(.horizontal, RunLabSpacing.xs)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if dynamicTypeSize.isAccessibilitySize {
                    button
                } else {
                    button
                        .padding(.leading, 22)
                }
            }
        }
        .padding(.horizontal, RunLabSpacing.md)
        .padding(.vertical, RunLabSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(tone.tintColor.opacity(0.1), in: shape)
        .overlay {
            shape.strokeBorder(tone.tintColor.opacity(0.28), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var leadingIndicator: some View {
        if tone == .syncing {
            ProgressView()
                .controlSize(.small)
                .tint(tone.tintColor)
                .accessibilityHidden(true)
        } else {
            Image(systemName: tone.symbolName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tone.tintColor)
                .accessibilityHidden(true)
        }
    }
}

struct RunLabEmptyStateView: View {
    let title: String
    let systemImage: String
    let description: String
    let onConnectTreadmill: (() -> Void)?
    let onLogManualRun: (() -> Void)?

    init(
        title: String = "No Runs Yet",
        systemImage: String = "figure.run",
        description: String = "Record an indoor run on Apple Watch, connect a treadmill, or log one manually.",
        onConnectTreadmill: (() -> Void)? = nil,
        onLogManualRun: (() -> Void)? = nil
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.onConnectTreadmill = onConnectTreadmill
        self.onLogManualRun = onLogManualRun
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(description)
        } actions: {
            VStack(spacing: RunLabSpacing.sm) {
                if let onConnectTreadmill {
                    Button(action: onConnectTreadmill) {
                        Label("Connect Treadmill", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                }

                if let onLogManualRun {
                    Button(action: onLogManualRun) {
                        Label("Log a Run", systemImage: "pencil.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                }
            }
            .padding(.top, RunLabSpacing.sm)
        }
    }
}
