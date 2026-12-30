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
        if abs(result.timeDeltaSeconds) < 0.5 {
            return "0:00"
        }
        return RunLabFormatting.formatSignedDurationDelta(seconds: result.timeDeltaSeconds)
    }

    private var deltaCaption: String {
        if result.timeDeltaSeconds <= -0.5 {
            return "faster flat equivalent"
        } else if result.timeDeltaSeconds >= 0.5 {
            return "slower flat equivalent"
        }
        return "essentially flat"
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
            "Delta \(deltaText), \(deltaCaption)",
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.sm) {
                    summary
                    Spacer(minLength: 0)
                    source
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: RunLabSpacing.md) { summary }
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) { summary }
                    }
                    source
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var actualColumn: some View {
        time("Actual", duration: actualTimeText, detail: "\(distanceText) · \(averageGradeText) avg")
    }

    private var flatColumn: some View {
        time("Flat-Equiv.", duration: flatTimeText, detail: flatPaceText)
    }

    private func time(_ title: String, duration: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(duration).font(.title.bold().monospacedDigit())
            Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var summary: some View {
        Text(deltaText)
            .font(.footnote.bold().monospacedDigit())
            .foregroundStyle(deltaColor)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, 3)
            .background(deltaColor.opacity(0.10), in: Capsule())
        Label("\(elevationText) climb", systemImage: "mountain.2")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private var source: some View {
        HStack {
            ProvenanceBadge(provenance: .experimentalEstimate, quality: quality, compact: true)
            if showsDisclosure || action != nil {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
