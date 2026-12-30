import Foundation

public enum LactateThresholdEstimator: Sendable {
    public static func estimate(session: MatchedRunSession) -> MetricAvailability<LactateThresholdResult> {
        estimateFromStages(VO2MaxEstimator.extractSteadyStages(from: session), isDemo: session.isDemo)
    }

    public static func estimateFromStages(_ stages: [VO2MaxStagePoint], isDemo: Bool = false) -> MetricAvailability<LactateThresholdResult> {
        let x = stages.map(\.speedKmh), y = stages.map(\.meanHeartRateBPM)
        let version = MethodVersion.lactateThresholdDeflection
        guard x.count >= 5, x[0] > 0, y.allSatisfy({ $0 > 0 }),
              zip(x, x.dropFirst()).allSatisfy(<), x.last! - x[0] >= 2.5, y.max()! - y.min()! >= 25,
              let line = RunRegression(x, y), line.sse > 1e-9 else {
            return .unavailable(reason: "Insufficient incremental stages or no curvature.",
                guidance: "Requires five ascending speeds spanning 2.5 km/h and 25 bpm.", methodVersion: version)
        }
        var best: LactateThresholdResult?
        for knot in x.dropFirst().dropLast() {
            let hinge = x.map { max(0, $0 - knot) }
            guard let projection = RunRegression(x, hinge) else { continue }
            let residual = zip(x, hinge).map { $1 - projection.intercept - projection.slope * $0 }
            guard let adjustment = RunRegression(residual, y), adjustment.slope < 0 else { continue }
            let slope = line.slope - adjustment.slope * projection.slope
            let intercept = line.intercept - adjustment.slope * projection.intercept
            let error = x.indices.reduce(0.0) { sum, i in
                let prediction = intercept + slope * x[i] + adjustment.slope * hinge[i]
                return sum + pow(prediction - y[i], 2)
            }
            let gain = 1 - error / line.sse
            guard slope > 0, gain > (best?.deflectionConfidence ?? 0.15) else { continue }
            best = .init(thresholdSpeedMetersPerSecond: knot / 3.6, thresholdHeartRateBPM: intercept + slope * knot,
                stageCount: x.count, deflectionConfidence: gain,
                methodNote: "Experimental HR deflection. Fit improvement does not establish a blood lactate threshold.")
        }
        guard let best else {
            return .unavailable(reason: "No clear downward slope change.", guidance: "The two-line model needs over 15% improvement.", methodVersion: version)
        }
        return .available(value: best, provenance: .experimentalEstimate, quality: isDemo ? .syntheticDemo : .good, methodVersion: version)
    }
}
