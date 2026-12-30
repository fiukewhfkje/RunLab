import RunLabCore
import SwiftUI

struct FlatEquivalentDeltaBanner: View {
    let result: FlatEquivalentResult
    let units: UnitPreference
    let quality: QualityFlag
    let showsDisclosure: Bool
    let action: (() -> Void)?

    init(
        result: FlatEquivalentResult,
        units: UnitPreference,
        quality: QualityFlag = .good,
        showsDisclosure: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.result = result
        self.units = units
        self.quality = quality
        self.showsDisclosure = showsDisclosure
        self.action = action
    }

    private var actualTimeText: String {
        RunLabFormatting.formatDuration(seconds: result.actualDurationSeconds)
    }

    private var flatTimeText: String {
        RunLabFormatting.formatDuration(seconds: result.estimatedFlatDurationSeconds)
    }

    private var deltaText: String {
        let delta = result.timeDeltaSeconds
        guard abs(delta) >= 0.5 else { return "Flat run" }
        let duration = RunLabFormatting.formatDuration(seconds: abs(delta))
        return delta < 0 ? "\(duration) faster on flat" : "\(duration) slower on flat"
    }

    private var deltaColor: Color {
        if result.timeDeltaSeconds <= -0.5 {
            return RunLabTheme.positiveDelta
        } else if result.timeDeltaSeconds >= 0.5 {
            return RunLabTheme.warning
        }
        return .secondary
    }

    private var elevationText: String {
        RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
    }

    private var averageGradeText: String {
        RunLabFormatting.formatGrade(percent: result.averageInclinePercent)
    }

    private var distanceText: String {
        RunLabFormatting.formatDistance(meters: result.actualDistanceMeters, units: units)
    }

    private var flatPaceText: String {
        RunLabFormatting.formatPace(
            metersPerSecond: result.equivalentFlatSpeedMetersPerSecond,
            units: units
        )
    }

    private var combinedAccessibilityLabel: String {
        var parts = [
            "Flat-Equivalent Time comparison",
            "Actual time \(actualTimeText) over \(distanceText) at \(averageGradeText) average grade",
            "Estimated flat-equivalent time \(flatTimeText) at \(flatPaceText)",
            deltaText,
            "Equivalent elevation gain \(elevationText)",
            "Source: \(MeasurementProvenance.experimentalEstimate.displayName)"
        ]
        if quality.showsWarningPill {
            parts.append("Quality: \(quality.displayLabel)")
        }
        return parts.joined(separator: ". ")
    }

    var body: some View {
        if let action {
            Button(action: action) {
                bannerContent
            }
            .buttonStyle(.plain)
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(combinedAccessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens flat-equivalent analysis details.")
        } else {
            bannerContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
        }
    }

    private var bannerContent: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.md) {
                    actualColumn
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    flatColumn
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    actualColumn
                    flatColumn
                }
            }

            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.sm) {
                    summary
                    Spacer(minLength: 0)
                    climb
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    summary
                    climb
                }
            }
            if quality.showsWarningPill {
                Label(quality.displayLabel, systemImage: quality.warningSymbolName)
                    .font(.caption)
                    .foregroundStyle(quality.warningTint)
            }
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var actualColumn: some View {
        time("Actual", duration: actualTimeText)
    }

    private var flatColumn: some View {
        time("Estimated Flat", duration: flatTimeText)
    }

    private func time(_ title: String, duration: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(duration)
                .font(.title2.bold().monospacedDigit())
                .fontDesign(.rounded)
        }
    }

    private var summary: some View {
        Text(deltaText)
            .font(.footnote.bold().monospacedDigit())
            .foregroundStyle(deltaColor)
    }

    private var climb: some View {
        HStack(spacing: RunLabSpacing.xs) {
            Label("+\(elevationText)", systemImage: "mountain.2")
            if showsDisclosure || action != nil {
                Image(systemName: "chevron.right").font(.caption.bold())
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}
