import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

enum RunLabTheme {
    // MARK: - Surfaces & Chrome

    static let canvasBackground = adaptiveColor(
        dark: rgb(0x0B, 0x0D, 0x11),
        light: systemGroupedBackground
    )

    static let surfacePrimary = adaptiveColor(
        dark: rgb(0x14, 0x18, 0x21),
        light: secondarySystemGroupedBackground
    )

    static let surfaceElevated = adaptiveColor(
        dark: rgb(0x1B, 0x21, 0x2E),
        light: tertiarySystemGroupedBackground
    )

    static let hairlineBorder = adaptiveColor(
        dark: rgba(1.0, 1.0, 1.0, 0.07),
        light: rgba(0.0, 0.0, 0.0, 0.07)
    )

    // MARK: - Single Committed App Tint

    /// Electric Volt (dark) / Deep Athletic Olive-Volt (light).
    static let tint = adaptiveColor(
        dark: rgb(0xC8, 0xFF, 0x2E),
        light: rgb(0x3D, 0x7A, 0x00)
    )

    /// High-contrast foreground for solid `tint`-filled buttons.
    static let onTint = adaptiveColor(
        dark: rgb(0x0B, 0x0D, 0x11),
        light: rgba(1.0, 1.0, 1.0, 1.0)
    )

    // MARK: - Telemetry Channel Palette

    static let heartRate = adaptiveColor(
        dark: rgb(0xFF, 0x4D, 0x6D),
        light: rgb(0xD9, 0x23, 0x44)
    )

    static let speed = adaptiveColor(
        dark: rgb(0x38, 0xBD, 0xF8),
        light: rgb(0x03, 0x69, 0xA1)
    )

    static let incline = adaptiveColor(
        dark: rgb(0xF5, 0x9E, 0x0B),
        light: rgb(0x92, 0x40, 0x0E)
    )

    static let vo2 = adaptiveColor(
        dark: rgb(0xA7, 0x8B, 0xFA),
        light: rgb(0x6D, 0x28, 0xD9)
    )

    static let positiveDelta = adaptiveColor(
        dark: rgb(0x34, 0xD3, 0x99),
        light: rgb(0x04, 0x78, 0x57)
    )

    static let warning = adaptiveColor(
        dark: rgb(0xFB, 0xBF, 0x24),
        light: rgb(0x92, 0x40, 0x0E)
    )

    static let critical = adaptiveColor(
        dark: rgb(0xF8, 0x71, 0x71),
        light: rgb(0xB9, 0x1C, 0x1C)
    )

    // MARK: - Provenance Badge Palette

    static let provenanceWatch = adaptiveColor(
        dark: rgb(0x93, 0xC5, 0xFD),
        light: rgb(0x1D, 0x4E, 0xD8)
    )

    static let provenanceTreadmill = adaptiveColor(
        dark: rgb(0x6E, 0xE7, 0xB7),
        light: rgb(0x06, 0x5F, 0x46)
    )

    static let provenanceManual = adaptiveColor(
        dark: rgb(0xFC, 0xD3, 0x4D),
        light: rgb(0x92, 0x40, 0x0E)
    )

    static let provenanceDerived = adaptiveColor(
        dark: rgb(0xCB, 0xD5, 0xE1),
        light: rgb(0x47, 0x55, 0x69)
    )

    static let provenanceExperimental = vo2

    // MARK: - Banner Fills

    static let demoBannerBackground = adaptiveColor(
        dark: rgba(251.0 / 255.0, 191.0 / 255.0, 36.0 / 255.0, 0.12),
        light: rgba(146.0 / 255.0, 64.0 / 255.0, 14.0 / 255.0, 0.08)
    )

    // MARK: - Color Construction

    #if canImport(UIKit)
    private typealias PlatformColor = UIColor

    private static var systemGroupedBackground: PlatformColor { .systemGroupedBackground }
    private static var secondarySystemGroupedBackground: PlatformColor { .secondarySystemGroupedBackground }
    private static var tertiarySystemGroupedBackground: PlatformColor { .tertiarySystemGroupedBackground }

    private static func rgb(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> PlatformColor {
        UIColor(
            red: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: 1.0
        )
    }

    private static func rgba(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat) -> PlatformColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func adaptiveColor(dark: PlatformColor, light: PlatformColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
    #else
    private static var systemGroupedBackground: Color { Color(white: 0.95) }
    private static var secondarySystemGroupedBackground: Color { .white }
    private static var tertiarySystemGroupedBackground: Color { Color(white: 0.98) }

    private static func rgb(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
        Color(
            red: Double(red) / 255.0,
            green: Double(green) / 255.0,
            blue: Double(blue) / 255.0
        )
    }

    private static func rgba(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }

    private static func adaptiveColor(dark: Color, light: Color) -> Color {
        dark
    }
    #endif
}

enum RunLabSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum RunLabRadius {
    static let compact: CGFloat = 12
    static let card: CGFloat = 16
}

extension AppearancePreference {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

extension MeasurementProvenance {
    var symbolName: String {
        switch self {
        case .watchMeasured: "applewatch"
        case .treadmillMeasured: "figure.indoor.run"
        case .manualInput: "pencil.line"
        case .derived: "function"
        case .experimentalEstimate: "flask"
        }
    }

    var badgeTint: Color {
        switch self {
        case .watchMeasured: RunLabTheme.provenanceWatch
        case .treadmillMeasured: RunLabTheme.provenanceTreadmill
        case .manualInput: RunLabTheme.provenanceManual
        case .derived: RunLabTheme.provenanceDerived
        case .experimentalEstimate: RunLabTheme.provenanceExperimental
        }
    }
}

extension QualityFlag {
    var showsWarningPill: Bool {
        switch self {
        case .exploratoryTeen, .partial, .gap, .syntheticDemo:
            true
        case .good, .interpolated, .stale, .ambiguous, .insufficientData:
            false
        }
    }

    var warningSymbolName: String {
        switch self {
        case .exploratoryTeen: "exclamationmark.triangle"
        case .partial: "chart.bar.xaxis"
        case .gap: "waveform.path.ecg"
        case .syntheticDemo: "testtube.2"
        case .interpolated: "point.topleft.down.to.point.bottomright.curvepath"
        case .stale: "clock.badge.exclamationmark"
        case .ambiguous: "questionmark.circle"
        case .insufficientData: "slash.circle"
        case .good: "checkmark.circle"
        }
    }

    var warningTint: Color {
        switch self {
        case .exploratoryTeen, .partial, .syntheticDemo, .stale, .interpolated, .ambiguous, .insufficientData:
            RunLabTheme.warning
        case .gap:
            RunLabTheme.critical
        case .good:
            RunLabTheme.positiveDelta
        }
    }
}

private struct RunLabSurfaceModifier: ViewModifier {
    let elevated: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(elevated ? RunLabTheme.surfaceElevated : RunLabTheme.surfacePrimary, in: shape)
            .overlay {
                shape.strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
            }
    }
}

struct RunLabPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(RunLabTheme.onTint)
            .padding(.horizontal, RunLabSpacing.lg)
            .multilineTextAlignment(.center)
            .padding(.vertical, RunLabSpacing.sm)
            .frame(minHeight: 48)
            .background(
                RunLabTheme.tint.opacity(isEnabled ? 1.0 : 0.4),
                in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct RunLabSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, RunLabSpacing.lg)
            .multilineTextAlignment(.center)
            .padding(.vertical, RunLabSpacing.sm)
            .frame(minHeight: 48)
            .background(
                RunLabTheme.surfaceElevated,
                in: shape
            )
            .overlay {
                shape.strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func runLabSurface(elevated: Bool = false, cornerRadius: CGFloat = RunLabRadius.card) -> some View {
        modifier(RunLabSurfaceModifier(elevated: elevated, cornerRadius: cornerRadius))
    }
}
