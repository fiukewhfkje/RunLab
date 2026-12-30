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

    private var actualSpeed: Double {
        result.actualDurationSeconds > 0 ? result.actualDistanceMeters / result.actualDurationSeconds : 0
    }

    private var flatSpeed: Double { result.equivalentFlatSpeedMetersPerSecond }

    private func paceText(_ speed: Double) -> String {
        RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
            .replacingOccurrences(of: units.paceUnitShort, with: " \(units.paceUnitShort)")
    }

    private var deltaText: String {
        guard actualSpeed > 0.1, flatSpeed > 0.1 else { return "—" }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        let delta = (unitMeters / flatSpeed - unitMeters / actualSpeed).rounded()
        let duration = delta == 0 ? "0:00" : RunLabFormatting.formatSignedDurationDelta(seconds: delta)
        return "\(duration) \(units.paceUnitShort)"
    }

    private var elevationText: String {
        RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
    }

    private var averageGradeText: String {
        RunLabFormatting.formatGrade(percent: result.averageInclinePercent)
    }

    private var combinedAccessibilityLabel: String {
        var parts = [
            "Estimated flat-adjusted pace \(paceText(flatSpeed))",
            "Actual pace \(paceText(actualSpeed)) at \(averageGradeText) average grade",
            "Pace difference \(deltaText)",
            "Equivalent elevation gain \(elevationText)"
        ]
        if quality.showsWarningPill {
            parts.append(quality.displayLabel)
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
            .accessibilityHint("Opens flat-adjusted pace details.")
        } else {
            bannerContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
        }
    }

    private var bannerContent: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.sm) {
                    paceSummary
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: RunLabSpacing.xs) {
                        deltaPill
                        climb
                    }
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    paceSummary
                    deltaPill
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

    private var paceSummary: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text("Flat-Adjusted Pace").font(.subheadline.weight(.medium))
            Text(paceText(flatSpeed))
                .font(.title2.bold().monospacedDigit())
                .fontDesign(.rounded)
            Text("vs \(paceText(actualSpeed)) actual · \(averageGradeText) avg")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var deltaPill: some View {
        Text(deltaText)
            .font(.footnote.bold().monospacedDigit())
            .foregroundStyle(RunLabTheme.positiveDelta)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, RunLabSpacing.xs)
            .background(RunLabTheme.positiveDelta.opacity(0.12), in: Capsule())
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
