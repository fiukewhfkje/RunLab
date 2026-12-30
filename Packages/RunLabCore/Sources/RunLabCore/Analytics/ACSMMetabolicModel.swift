import Foundation

public enum ACSMMetabolicModel: Sendable {
    public static func runningVO2(speedMetersPerSecond speed: Double, inclinePercent: Double?) -> Double? {
        guard let grade = inclinePercent, grade >= 0, speed >= 8.04 / 3.6 else { return nil }
        let v = speed * 60
        let cost = 3.5 + 0.2 * v + 0.9 * v * (grade / 100)
        return cost.isFinite ? cost : nil
    }

    public static func evaluate(speedMetersPerSecond: Double, inclinePercent: Double?) -> MetricAvailability<Double> {
        guard let cost = runningVO2(speedMetersPerSecond: speedMetersPerSecond, inclinePercent: inclinePercent) else {
            return .unavailable(reason: "Running demand requires known nonnegative grade and speed ≥ 8.04 km/h.",
                                guidance: "Check treadmill speed and incline telemetry.", methodVersion: MethodVersion.acsmRunning)
        }
        return .available(value: cost, provenance: .experimentalEstimate, quality: .good,
                          methodVersion: MethodVersion.acsmRunning, note: "Estimated steady running demand.")
    }
}
