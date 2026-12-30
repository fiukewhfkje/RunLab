import RunLabCore
import SwiftUI

struct FlatEquivalentDeltaBanner: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            headerRow

            comparisonLayout

            Rectangle()
                .fill(RunLabTheme.hairlineBorder)
                .frame(height: 1)

            footerRow
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private var headerRow: some View {
        let badge = ProvenanceBadge(
            provenance: .experimentalEstimate,
            quality: quality.showsWarningPill ? quality : nil,
            compact: true
        )

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Flat-Equivalent Time")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: RunLabSpacing.xs)
                    disclosureChevron
                }
                badge
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    Text("Flat-Equivalent Time")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: RunLabSpacing.xs)
                    badge
                    disclosureChevron
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Flat-Equivalent Time")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Spacer(minLength: RunLabSpacing.xs)
                        disclosureChevron
                    }
                    badge
                }
            }
        }
    }

    @ViewBuilder
    private var disclosureChevron: some View {
        if showsDisclosure || action != nil {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var comparisonLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                actualColumn
                HStack(spacing: RunLabSpacing.sm) {
                    Image(systemName: "arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(height: 1)
                }
                flatColumn
            }
        } else {
            HStack(alignment: .center, spacing: RunLabSpacing.md) {
                actualColumn
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                flatColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var actualColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Actual")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(actualTimeText)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text("\(distanceText) · \(averageGradeText) avg")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var flatColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Flat-Equiv.")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(flatTimeText)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text("\(flatPaceText) pace")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var footerRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                deltaSummary
                elevationSummary
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: RunLabSpacing.md) {
                    deltaSummary
                    Spacer(minLength: RunLabSpacing.xs)
                    elevationSummary
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    deltaSummary
                    elevationSummary
                }
            }
        }
    }

    private var deltaSummary: some View {
        HStack(spacing: RunLabSpacing.xs) {
            Text(deltaText)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(deltaColor)
                .padding(.horizontal, RunLabSpacing.sm)
                .padding(.vertical, 3)
                .background(deltaColor.opacity(0.14), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)

            Text(deltaCaption)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var elevationSummary: some View {
        Label {
            Text("+\(elevationText) equiv.")
                .font(.footnote.weight(.medium).monospacedDigit())
        } icon: {
            Image(systemName: "mountain.2")
                .imageScale(.small)
                .foregroundStyle(RunLabTheme.incline)
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: true, vertical: false)
    }
}
