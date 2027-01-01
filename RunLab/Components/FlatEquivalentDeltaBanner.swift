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
    }

    private var deltaSeconds: Double? {
        guard actualSpeed.isFinite, actualSpeed > 0.1,
              flatSpeed.isFinite, flatSpeed > 0.1 else { return nil }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        let delta = (unitMeters / flatSpeed - unitMeters / actualSpeed).rounded()
        return delta.isFinite ? delta : nil
    }

    private var deltaText: String {
        guard let delta = deltaSeconds else { return "—" }
        let duration = delta == 0 ? "0:00" : RunLabFormatting.formatSignedDurationDelta(seconds: delta)
        return "\(duration)\(units.paceUnitShort)"
    }

    private var deltaColor: Color {
        guard let delta = deltaSeconds else { return .secondary }
        if delta <= -0.5 { return RunLabTheme.positiveDelta }
        if delta >= 0.5 { return RunLabTheme.warning }
        return .secondary
    }

    private var elevationText: String {
        RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
    }

    private var averageGradeText: String {
        RunLabFormatting.formatGrade(percent: result.averageInclinePercent)
    }

    private var combinedAccessibilityLabel: String {
        var parts = [
            "Flat pace \(paceText(flatSpeed))",
            "vs \(paceText(actualSpeed)) at \(averageGradeText) grade",
            "Pace difference \(deltaText)",
            "Elevation gain \(elevationText)"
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
            .accessibilityHint("Opens flat pace details.")
        } else {
            bannerContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
        }
    }

    private var bannerContent: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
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
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var paceSummary: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text("Flat Pace")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(paceText(flatSpeed))
                .font(.title2.bold().monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
            Text("vs \(paceText(actualSpeed)) · \(averageGradeText) grade")
                .font(.caption.monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
        }
    }

    private var deltaPill: some View {
        Text(deltaText)
            .font(.footnote.bold().monospacedDigit())
            .fontDesign(.rounded)
            .foregroundStyle(deltaColor)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, RunLabSpacing.xs)
            .background(deltaColor.opacity(0.14), in: Capsule())
    }

    private var climb: some View {
        HStack(spacing: RunLabSpacing.xs) {
            HStack(spacing: 3) {
                Image(systemName: "mountain.2")
                    .foregroundStyle(RunLabTheme.incline)
                Text("+\(elevationText)")
            }
            if showsDisclosure || action != nil {
                Image(systemName: "chevron.right").font(.caption.bold())
            }
        }
        .font(.footnote.monospacedDigit())
        .fontDesign(.rounded)
        .foregroundStyle(.secondary)
    }
}
