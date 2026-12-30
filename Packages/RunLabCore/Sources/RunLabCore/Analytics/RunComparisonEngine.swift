import Foundation

public struct RunMetricDelta: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let runAFormatted: String
    public let runBFormatted: String
    public let deltaFormatted: String
    public let provenance: MeasurementProvenance

    public init(
        id: String,
        label: String,
        runAFormatted: String,
        runBFormatted: String,
        deltaFormatted: String,
        provenance: MeasurementProvenance
    ) {
        self.id = id
        self.label = label
        self.runAFormatted = runAFormatted
        self.runBFormatted = runBFormatted
        self.deltaFormatted = deltaFormatted
        self.provenance = provenance
    }
}

public struct RunComparisonResult: Sendable, Equatable {
    public let sessionA: MatchedRunSession
    public let sessionB: MatchedRunSession
    public let rows: [RunMetricDelta]
    public let headlines: [String]

    public init(
        sessionA: MatchedRunSession,
        sessionB: MatchedRunSession,
        rows: [RunMetricDelta],
        headlines: [String]
    ) {
        self.sessionA = sessionA
        self.sessionB = sessionB
        self.rows = rows
        self.headlines = headlines
    }
}

public enum RunComparisonEngine: Sendable {
    private static let missing = "—"

    public static func compare(
        sessionA: MatchedRunSession,
        analysisA: WorkoutAnalysisSnapshot,
        sessionB: MatchedRunSession,
        analysisB: WorkoutAnalysisSnapshot,
        units: UnitPreference
    ) -> RunComparisonResult {
        let distA = finitePositive(sessionA.primaryDistanceMeters?.value)
        let distB = finitePositive(sessionB.primaryDistanceMeters?.value)
        let distProv = combinedProvenance(
            sessionA.primaryDistanceMeters?.provenance,
            sessionB.primaryDistanceMeters?.provenance,
            fallback: .derived
        )

        let durA = finitePositive(sessionA.activeDurationSeconds)
        let durB = finitePositive(sessionB.activeDurationSeconds)

        let speedA = finitePositive(analysisA.averageSpeedMetersPerSecond)
        let speedB = finitePositive(analysisB.averageSpeedMetersPerSecond)

        let gradeA = finiteValue(analysisA.averageInclinePercent)
        let gradeB = finiteValue(analysisB.averageInclinePercent)

        let flatA = finitePositive(analysisA.flatEquivalent.value?.estimatedFlatDurationSeconds)
        let flatB = finitePositive(analysisB.flatEquivalent.value?.estimatedFlatDurationSeconds)

        let climbA = finiteValue(analysisA.flatEquivalent.value?.equivalentElevationGainMeters)
        let climbB = finiteValue(analysisB.flatEquivalent.value?.equivalentElevationGainMeters)

        let avgHRA = finitePositive(analysisA.averageHeartRateBPM)
        let avgHRB = finitePositive(analysisB.averageHeartRateBPM)

        let peakHRA = finitePositive(analysisA.peakHeartRateBPM)
        let peakHRB = finitePositive(analysisB.peakHeartRateBPM)

        let effA = finitePositive(analysisA.efficiency.value?.metersPerBeat)
        let effB = finitePositive(analysisB.efficiency.value?.metersPerBeat)

        let driftA = finiteValue(analysisA.cardiacDrift.value?.driftPercent)
        let driftB = finiteValue(analysisB.cardiacDrift.value?.driftPercent)

        let cadA = finitePositive(analysisA.biomechanics.value?.cadenceStepsPerMinute)
        let cadB = finitePositive(analysisB.biomechanics.value?.cadenceStepsPerMinute)

        let stepA = finitePositive(analysisA.biomechanics.value?.averageStepLengthMeters)
        let stepB = finitePositive(analysisB.biomechanics.value?.averageStepLengthMeters)

        let agreeA = finiteValue(analysisA.deviceAgreement.value?.signedDisagreementPercent)
        let agreeB = finiteValue(analysisB.deviceAgreement.value?.signedDisagreementPercent)

        let rows: [RunMetricDelta] = [
            RunMetricDelta(
                id: "distance",
                label: "Distance",
                runAFormatted: distA.map { RunLabFormatting.formatDistance(meters: $0, units: units) } ?? missing,
                runBFormatted: distB.map { RunLabFormatting.formatDistance(meters: $0, units: units) } ?? missing,
                deltaFormatted: formatSignedDelta(distA, distB) { delta in
                    let converted = RunLabFormatting.distanceValue(meters: delta, units: units)
                    return formatSignedNumber(converted, decimals: 2, suffix: " \(units.distanceUnitShort)")
                },
                provenance: distProv
            ),
            RunMetricDelta(
                id: "duration",
                label: "Active Duration",
                runAFormatted: durA.map(RunLabFormatting.formatDuration(seconds:)) ?? missing,
                runBFormatted: durB.map(RunLabFormatting.formatDuration(seconds:)) ?? missing,
                deltaFormatted: formatSignedDelta(durA, durB, RunLabFormatting.formatSignedDurationDelta(seconds:)),
                provenance: .derived
            ),
            RunMetricDelta(
                id: "speed_pace",
                label: "Avg Speed / Pace",
                runAFormatted: speedA.map { formatSpeedPace($0, units: units) } ?? missing,
                runBFormatted: speedB.map { formatSpeedPace($0, units: units) } ?? missing,
                deltaFormatted: formatSpeedPaceDelta(speedA, speedB, units: units),
                provenance: .derived
            ),
            RunMetricDelta(
                id: "avg_incline",
                label: "Avg Incline",
                runAFormatted: gradeA.map(RunLabFormatting.formatGrade(percent:)) ?? missing,
                runBFormatted: gradeB.map(RunLabFormatting.formatGrade(percent:)) ?? missing,
                deltaFormatted: formatSignedDelta(gradeA, gradeB) { formatSignedNumber($0, decimals: 1, suffix: "%") },
                provenance: combinedProvenance(
                    gradeA == nil ? nil : (sessionA.treadmillSession?.manualEntry?.averageInclinePercent != nil ? .manualInput : .treadmillMeasured),
                    gradeB == nil ? nil : (sessionB.treadmillSession?.manualEntry?.averageInclinePercent != nil ? .manualInput : .treadmillMeasured),
                    fallback: .treadmillMeasured
                )
            ),
            RunMetricDelta(
                id: "flat_equiv_time",
                label: "Flat-Equiv. Time",
                runAFormatted: flatA.map(RunLabFormatting.formatDuration(seconds:)) ?? missing,
                runBFormatted: flatB.map(RunLabFormatting.formatDuration(seconds:)) ?? missing,
                deltaFormatted: formatSignedDelta(flatA, flatB, RunLabFormatting.formatSignedDurationDelta(seconds:)),
                provenance: .derived
            ),
            RunMetricDelta(
                id: "equiv_climb",
                label: "Equiv. Climb",
                runAFormatted: climbA.map { RunLabFormatting.formatElevation(meters: $0, units: units) } ?? missing,
                runBFormatted: climbB.map { RunLabFormatting.formatElevation(meters: $0, units: units) } ?? missing,
                deltaFormatted: formatSignedDelta(climbA, climbB) { delta in
                    let converted = RunLabFormatting.elevationValue(meters: delta, units: units)
                    return formatSignedNumber(converted, decimals: 0, suffix: " \(units.elevationUnitShort)")
                },
                provenance: .derived
            ),
            RunMetricDelta(
                id: "avg_hr",
                label: "Avg HR",
                runAFormatted: avgHRA.map { formatBPM($0) } ?? missing,
                runBFormatted: avgHRB.map { formatBPM($0) } ?? missing,
                deltaFormatted: formatSignedDelta(avgHRA, avgHRB) { formatSignedNumber($0, decimals: 0, suffix: " bpm") },
                provenance: .watchMeasured
            ),
            RunMetricDelta(
                id: "peak_hr",
                label: "Peak HR",
                runAFormatted: peakHRA.map { formatBPM($0) } ?? missing,
                runBFormatted: peakHRB.map { formatBPM($0) } ?? missing,
                deltaFormatted: formatSignedDelta(peakHRA, peakHRB) { formatSignedNumber($0, decimals: 0, suffix: " bpm") },
                provenance: .watchMeasured
            ),
            RunMetricDelta(
                id: "efficiency",
                label: "Aerobic Efficiency",
                runAFormatted: effA.map { String(format: "%.2f m/beat", $0) } ?? missing,
                runBFormatted: effB.map { String(format: "%.2f m/beat", $0) } ?? missing,
                deltaFormatted: formatSignedDelta(effA, effB) { formatSignedNumber($0, decimals: 2, suffix: " m/beat") },
                provenance: .derived
            ),
            RunMetricDelta(
                id: "cardiac_drift",
                label: "Cardiac Drift",
                runAFormatted: driftA.map { formatSignedNumber($0, decimals: 1, suffix: "%") } ?? missing,
                runBFormatted: driftB.map { formatSignedNumber($0, decimals: 1, suffix: "%") } ?? missing,
                deltaFormatted: formatSignedDelta(driftA, driftB) { formatSignedNumber($0, decimals: 1, suffix: "%") },
                provenance: .derived
            ),
            RunMetricDelta(
                id: "cadence",
                label: "Cadence",
                runAFormatted: cadA.map { String(format: "%.0f spm", $0) } ?? missing,
                runBFormatted: cadB.map { String(format: "%.0f spm", $0) } ?? missing,
                deltaFormatted: formatSignedDelta(cadA, cadB) { formatSignedNumber($0, decimals: 0, suffix: " spm") },
                provenance: .watchMeasured
            ),
            RunMetricDelta(
                id: "step_length",
                label: "Step Length",
                runAFormatted: stepA.map { formatStepLength($0, units: units) } ?? missing,
                runBFormatted: stepB.map { formatStepLength($0, units: units) } ?? missing,
                deltaFormatted: formatSignedDelta(stepA, stepB) { delta in
                    let converted = units == .imperial ? delta * RunLabFormatting.feetPerMeter : delta
                    return formatSignedNumber(converted, decimals: 2, suffix: " \(units.stepLengthUnitShort)")
                },
                provenance: .derived
            ),
            RunMetricDelta(
                id: "device_disagreement",
                label: "Watch vs Treadmill",
                runAFormatted: agreeA.map { formatSignedNumber($0, decimals: 1, suffix: "%") } ?? missing,
                runBFormatted: agreeB.map { formatSignedNumber($0, decimals: 1, suffix: "%") } ?? missing,
                deltaFormatted: formatSignedDelta(agreeA, agreeB) { formatSignedNumber($0, decimals: 1, suffix: "%") },
                provenance: .derived
            )
        ]

        let headlines = buildHeadlines(
            distA: distA,
            distB: distB,
            flatA: flatA,
            flatB: flatB,
            gradeA: gradeA,
            gradeB: gradeB,
            effA: effA,
            effB: effB,
            units: units
        )

        return RunComparisonResult(
            sessionA: sessionA,
            sessionB: sessionB,
            rows: rows,
            headlines: headlines
        )
    }

    private static func buildHeadlines(
        distA: Double?,
        distB: Double?,
        flatA: TimeInterval?,
        flatB: TimeInterval?,
        gradeA: Double?,
        gradeB: Double?,
        effA: Double?,
        effB: Double?,
        units: UnitPreference
    ) -> [String] {
        var lines: [String] = []

        if let a = flatA, let b = flatB {
            let delta = b - a
            if abs(delta) < 1 {
                lines.append("Flat-equivalent times matched within 1 second.")
            } else {
                let fasterLabel = delta < 0 ? "Run B" : "Run A"
                let absDiff = RunLabFormatting.formatDuration(seconds: abs(delta))
                var sentence = "\(fasterLabel) was \(absDiff) faster in flat-equivalent time"
                if let gA = gradeA, let gB = gradeB {
                    let gradeDiff = delta < 0 ? (gB - gA) : (gA - gB)
                    if abs(gradeDiff) >= 0.2 {
                        let relation = gradeDiff > 0 ? "despite" : "with"
                        let direction = gradeDiff > 0 ? "higher" : "lower"
                        sentence += " \(relation) \(String(format: "%.1f%%", abs(gradeDiff))) \(direction) average grade"
                    }
                }
                lines.append("\(sentence).")
            }
        }

        if let a = effA, let b = effB {
            let delta = b - a
            let formattedDelta = formatSignedNumber(delta, decimals: 2, suffix: " m/beat")
            lines.append(String(format: "Aerobic efficiency changed by %@ (%.2f → %.2f).", formattedDelta, a, b))
        }

        if let a = distA, let b = distB, abs(b - a) >= 50 || lines.isEmpty {
            let delta = b - a
            if abs(delta) < 10 {
                lines.append(
                    "Both runs covered \(RunLabFormatting.formatDistance(meters: a, units: units))."
                )
            } else {
                let longer = delta > 0 ? "Run B" : "Run A"
                let shorter = delta > 0 ? "Run A" : "Run B"
                let diffFormatted = RunLabFormatting.formatDistance(meters: abs(delta), units: units)
                let aFormatted = RunLabFormatting.formatDistance(meters: a, units: units)
                let bFormatted = RunLabFormatting.formatDistance(meters: b, units: units)
                lines.append("\(longer) covered \(diffFormatted) more than \(shorter) (\(aFormatted) → \(bFormatted)).")
            }
        }

        if lines.isEmpty {
            lines.append("Insufficient overlapping metrics for a side-by-side comparison.")
        }

        return Array(lines.prefix(3))
    }

    private static func finiteValue(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    private static func finitePositive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func combinedProvenance(
        _ first: MeasurementProvenance?,
        _ second: MeasurementProvenance?,
        fallback: MeasurementProvenance
    ) -> MeasurementProvenance {
        switch (first, second) {
        case let (a?, b?) where a == b: a
        case (_?, _?): .derived
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): fallback
        }
    }

    private static func formatBPM(_ value: Double) -> String {
        String(format: "%.0f bpm", value)
    }

    private static func formatStepLength(_ meters: Double, units: UnitPreference) -> String {
        let converted = units == .imperial ? meters * RunLabFormatting.feetPerMeter : meters
        return String(format: "%.2f %@", converted, units.stepLengthUnitShort)
    }

    private static func formatSpeedPace(_ metersPerSecond: Double, units: UnitPreference) -> String {
        let speed = RunLabFormatting.formatSpeed(metersPerSecond: metersPerSecond, units: units)
        let pace = RunLabFormatting.formatPace(metersPerSecond: metersPerSecond, units: units)
        return pace == missing ? speed : "\(speed) (\(pace))"
    }

    private static func formatSpeedPaceDelta(_ a: Double?, _ b: Double?, units: UnitPreference) -> String {
        guard let a, let b else { return missing }
        let speedDelta = RunLabFormatting.speedValue(metersPerSecond: b - a, units: units)
        let speedPart = formatSignedNumber(speedDelta, decimals: 1, suffix: " \(units.speedUnitShort)")
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        guard a > 0.1, b > 0.1 else { return speedPart }
        let paceDelta = (unitMeters / b) - (unitMeters / a)
        guard paceDelta.isFinite, abs(paceDelta) < 3600 else { return speedPart }
        let pacePart = RunLabFormatting.formatSignedDurationDelta(seconds: paceDelta)
        return "\(speedPart) (\(pacePart)\(units.paceUnitShort))"
    }

    private static func formatSignedDelta(
        _ a: Double?,
        _ b: Double?,
        _ formatter: (Double) -> String
    ) -> String {
        guard let a, let b else { return missing }
        let delta = b - a
        guard delta.isFinite else { return missing }
        return formatter(delta)
    }

    private static func formatSignedNumber(_ value: Double, decimals: Int, suffix: String) -> String {
        guard value.isFinite else { return missing }
        let threshold = 0.5 * pow(10.0, -Double(decimals))
        if abs(value) < threshold {
            return String(format: "%.\(decimals)f%@", 0.0, suffix)
        }
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))\(suffix)"
    }
}
