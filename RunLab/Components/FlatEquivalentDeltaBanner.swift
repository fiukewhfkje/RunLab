import RunLabCore
import SwiftUI

struct MetricExplanation: Identifiable {
    struct Detail: Identifiable {
        let id: String
        let label: String
        let value: String

        init(_ label: String, _ value: String) {
            self.id = label
            self.label = label
            self.value = value
        }
    }

    let id: String
    let title: String
    let value: String
    let unit: String?
    let summary: String
    let details: [Detail]
    let source: String
    let limitations: [String]

    init(
        id: String,
        title: String,
        value: String,
        unit: String? = nil,
        summary: String,
        details: [Detail] = [],
        source: String,
        limitations: [String]
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.unit = unit
        self.summary = summary
        self.details = details
        self.source = source
        self.limitations = limitations
    }
}

struct MetricExplanationSheet: View {
    let explanation: MetricExplanation

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(explanation.value)
                                .font(.title.bold().monospacedDigit())
                                .fontDesign(.rounded)
                                .foregroundStyle(.primary)
                            if let unit = explanation.unit {
                                Text(unit)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(explanation.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, RunLabSpacing.xs)
                }

                if !explanation.details.isEmpty {
                    Section("Details") {
                        ForEach(explanation.details) { detail in
                            if typeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(detail.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(detail.value)
                                        .font(.subheadline.weight(.medium).monospacedDigit())
                                        .fontDesign(.rounded)
                                        .foregroundStyle(.primary)
                                }
                                .padding(.vertical, 2)
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.md) {
                                    Text(detail.label)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: RunLabSpacing.sm)
                                    Text(detail.value)
                                        .font(.subheadline.weight(.medium).monospacedDigit())
                                        .fontDesign(.rounded)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.trailing)
                                }
                            }
                        }
                    }
                }

                Section("Data Source") {
                    Text(explanation.source)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !explanation.limitations.isEmpty {
                    Section("Limitations") {
                        ForEach(explanation.limitations.indices, id: \.self) { index in
                            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                                Text("•")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text(explanation.limitations[index])
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .navigationTitle(explanation.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct FlatEquivalentDeltaBanner: View {
    let result: FlatEquivalentResult
    let units: UnitPreference
    let quality: QualityFlag
    let provenance: MeasurementProvenance?
    let note: String?
    let showsDisclosure: Bool
    let action: (() -> Void)?

    @State private var showingExplanation = false

    init(
        result: FlatEquivalentResult,
        units: UnitPreference,
        quality: QualityFlag = .good,
        provenance: MeasurementProvenance? = nil,
        note: String? = nil,
        showsDisclosure: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.result = result
        self.units = units
        self.quality = quality
        self.provenance = provenance
        self.note = note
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
        guard actualSpeed > 0.1, flatSpeed > 0.1 else { return nil }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        return (unitMeters / flatSpeed - unitMeters / actualSpeed).rounded()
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

    private var peakGradeText: String {
        RunLabFormatting.formatGrade(percent: result.peakInclinePercent)
    }

    private var explanation: MetricExplanation {
        let distanceText = RunLabFormatting.formatDistance(meters: result.actualDistanceMeters, units: units)
        let actualTimeText = RunLabFormatting.formatWorkoutTime(result.actualDurationSeconds)
        let flatTimeText = RunLabFormatting.formatWorkoutTime(result.estimatedFlatDurationSeconds)
        let timeDelta = result.timeDeltaSeconds.rounded()
        let timeDeltaText = timeDelta == 0 ? "0:00" : RunLabFormatting.formatSignedDurationDelta(seconds: timeDelta)

        var details: [MetricExplanation.Detail] = [
            .init("Actual Pace", paceText(actualSpeed)),
            .init("Pace Difference", deltaText),
            .init("Distance Used", distanceText),
            .init("Duration Used", actualTimeText),
            .init("Est. Flat Duration", "\(flatTimeText) (\(timeDeltaText))"),
            .init("Average Grade", averageGradeText)
        ]
        if result.peakInclinePercent.isFinite, result.peakInclinePercent > result.averageInclinePercent + 0.05 {
            details.append(.init("Peak Grade", peakGradeText))
        }
        details.append(.init("Equivalent Climb", "+\(elevationText)"))
        if quality != .good {
            details.append(.init("Quality", quality.displayLabel))
        }

        let sourceBase = provenance?.displayName ?? MeasurementProvenance.experimentalEstimate.displayName
        let source = if let note, !note.isEmpty {
            "\(sourceBase). \(note)"
        } else {
            "\(sourceBase). Derived from recorded distance, moving duration, and incline."
        }

        var limitations: [String] = [
            "Estimates the equivalent flat pace using the Minetti (2002) running energy-cost curve, with grade clamped between −15% and +30%.",
            "Assumes steady treadmill conditions. It does not measure belt calibration, rail holding, fatigue, wind, or turns."
        ]
        if let note, note.localizedCaseInsensitiveContains("manual") || note.localizedCaseInsensitiveContains("elevation") {
            limitations.append("Uses a single average grade for the whole run, so individual hills or intervals are not modeled separately.")
        }
        if quality == .partial {
            limitations.append("Only covers moving time that had recorded grade data (at least 80% required).")
        } else if quality == .syntheticDemo {
            limitations.append("Generated from synthetic demo data, not a real workout.")
        }

        return MetricExplanation(
            id: "flat_pace",
            title: "Flat Pace",
            value: paceText(flatSpeed),
            summary: "Estimates what your pace would be on flat ground for the same energy cost as running at \(averageGradeText) average grade.",
            details: details,
            source: source,
            limitations: limitations
        )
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
        Button {
            if let action {
                action()
            } else {
                showingExplanation = true
            }
        } label: {
            bannerContent
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(combinedAccessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(action != nil ? "Opens flat pace details." : "Shows how flat pace is calculated.")
        .sheet(isPresented: $showingExplanation) {
            MetricExplanationSheet(explanation: explanation)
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
            HStack(spacing: RunLabSpacing.xs) {
                Text("Flat Pace")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                if action == nil && !showsDisclosure {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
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
