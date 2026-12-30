import RunLabCore
import SwiftUI

struct HealthPermissionGuidanceCard: View {
    let state: HealthAuthorizationState
    let isRequesting: Bool
    let onRequestAccess: () -> Void
    let onOpenSettings: (() -> Void)?

    init(
        state: HealthAuthorizationState,
        isRequesting: Bool = false,
        onRequestAccess: @escaping () -> Void,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.state = state
        self.isRequesting = isRequesting
        self.onRequestAccess = onRequestAccess
        self.onOpenSettings = onOpenSettings
    }

    private var bodyCopy: String {
        switch state {
        case .notAvailableOnDevice: "Apple Health is unavailable on this device."
        case .notRequested: "Read indoor runs and heart rate."
        case .requested, .failed: "Allow access in Health → Sharing → Apps → RunLab."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Label(state == .failed ? "Connection Failed" : "Apple Health", systemImage: "heart.text.square")
                .font(.headline)
                .labelStyle(.titleAndIcon)
            Text(bodyCopy)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if state != .notAvailableOnDevice {
                Button(action: onRequestAccess) {
                    HStack {
                        if isRequesting { ProgressView().tint(RunLabTheme.onTint) }
                        Text(isRequesting ? "Requesting…" : state == .notRequested ? "Connect Apple Health" : "Retry Access")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .disabled(isRequesting)

                if let onOpenSettings {
                    Button(action: onOpenSettings) {
                        Text("Open Settings").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .font(.subheadline)
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }
}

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
    let onExploreDemoMode: (() -> Void)?

    init(
        title: String = "No Runs Yet",
        systemImage: String = "figure.indoor.run",
        description: String = "Connect your treadmill, sync Apple Health, or try demo runs.",
        onConnectTreadmill: (() -> Void)? = nil,
        onLogManualRun: (() -> Void)? = nil,
        onExploreDemoMode: (() -> Void)? = nil
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.onConnectTreadmill = onConnectTreadmill
        self.onLogManualRun = onLogManualRun
        self.onExploreDemoMode = onExploreDemoMode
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

                if let onExploreDemoMode {
                    Button(action: onExploreDemoMode) {
                        Label("Try Demo Runs", systemImage: "testtube.2")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(RunLabTheme.tint)
                            .frame(minHeight: 44)
                            .padding(.horizontal, RunLabSpacing.md)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, RunLabSpacing.sm)
        }
    }
}
