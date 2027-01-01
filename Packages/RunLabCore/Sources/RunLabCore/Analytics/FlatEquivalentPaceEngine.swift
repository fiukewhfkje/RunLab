import Foundation

public enum FlatEquivalentPaceEngine: Sendable {
    public static func inclinePercent(elevationAscendedMeters: Double, distanceMeters: Double) -> Double? {
        guard elevationAscendedMeters.isFinite, elevationAscendedMeters > 0,
              distanceMeters.isFinite, distanceMeters > 0 else { return nil }
        let sinTheta = elevationAscendedMeters / distanceMeters
        guard sinTheta > 0, sinTheta < 0.30 else { return nil }
        return min(30.0, (sinTheta / sqrt(max(1e-6, 1 - sinTheta * sinTheta))) * 100)
    }

    public static func costRatio(inclinePercent: Double) -> Double {
        let i = min(0.30, max(-0.15, inclinePercent / 100))
        let cost = ((((155.4 * i - 30.4) * i - 43.3) * i + 46.3) * i + 19.5) * i + 3.6
        return max(0.70, cost / 3.6)
    }

    public static func evaluate(session: MatchedRunSession) -> MetricAvailability<FlatEquivalentResult> {
        guard session.isIndoorRun else {
            return .unavailable(reason: "Requires an indoor run.", guidance: nil, methodVersion: MethodVersion.flatEquivalentMinetti)
        }
        var moving = 0.0, known = 0.0, distance = 0.0, flat = 0.0, climb = 0.0, sum = 0.0
        var peak = -Double.infinity
        func add(_ dt: Double, _ meters: Double, _ incline: Double?) {
            moving += dt
            guard let incline, incline.isFinite else { return }
            let grade = min(30, max(-15, incline))
            known += dt
            distance += meters
            flat += dt / costRatio(inclinePercent: grade)
            climb += max(0, meters * sin(atan(grade / 100)))
            sum += dt * grade
            peak = max(peak, grade)
        }
        let note: String
        if let manual = session.treadmillSession?.manualEntry, let grade = manual.averageInclinePercent,
           session.activeDurationSeconds > 0, manual.totalDistanceMeters > 0 {
            add(session.activeDurationSeconds, manual.totalDistanceMeters, grade)
            note = "Based on manual console totals."
        } else {
            let data = RunData(session)
            moving = data.unobservedSeconds
            for step in data.spans where step.speed > 0.5 { add(step.seconds, step.meters, step.grade) }
            if known == 0,
               let watch = session.healthKitWorkout, watch.hasMatchingMachineDuration, watch.activeDurationSeconds > 0,
               let elevation = watch.elevationAscendedMeters, let meters = watch.watchTotalDistanceMeters,
               let grade = inclinePercent(elevationAscendedMeters: elevation, distanceMeters: meters) {
                moving = 0
                add(watch.activeDurationSeconds, meters, grade)
                note = "Based on Apple Watch treadmill elevation."
            } else {
                note = "Includes only moving time with recorded grade."
            }
        }
        guard known > 0, known + 0.001 >= 0.8 * moving, distance > 0, distance.isFinite, flat.isFinite, sum.isFinite else {
            return .unavailable(reason: "Insufficient moving distance or incline coverage.",
                guidance: "Include grade for at least 80% of moving time or supply a console average.",
                methodVersion: MethodVersion.flatEquivalentMinetti)
        }
        let value = FlatEquivalentResult(actualDistanceMeters: distance, actualDurationSeconds: known,
            estimatedFlatDurationSeconds: flat, timeDeltaSeconds: flat - known,
            equivalentFlatSpeedMetersPerSecond: distance / flat, equivalentElevationGainMeters: climb,
            averageInclinePercent: sum / known, peakInclinePercent: peak)
        return .available(value: value, provenance: .experimentalEstimate,
            quality: session.isDemo ? .syntheticDemo : known + 0.001 < moving ? .partial : .good,
            methodVersion: MethodVersion.flatEquivalentMinetti,
            note: note)
    }
}
