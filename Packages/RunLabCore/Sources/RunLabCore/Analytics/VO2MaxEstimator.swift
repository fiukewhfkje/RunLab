import Foundation

struct RunRegression {
    let slope: Double
    let intercept: Double
    let sse: Double
    let sxx: Double
    let meanX: Double
    let rSquared: Double

    init?(_ x: [Double], _ y: [Double]) {
        guard let mx = x.runMean, let my = y.runMean, x.count == y.count else { return nil }
        let xx = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard xx > 0 else { return nil }
        let b = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / xx
        let a = my - b * mx
        let error = zip(x, y).reduce(0) { $0 + pow($1.1 - a - b * $1.0, 2) }
        let total = y.reduce(0) { $0 + pow($1 - my, 2) }
        guard error.isFinite, total.isFinite else { return nil }
        slope = b
        intercept = a
        sse = error
        sxx = xx
        meanX = mx
        rSquared = total > 0 ? max(0, 1 - error / total) : 0
    }
}

public enum VO2MaxEstimator: Sendable {
    private static func refused(_ reason: String) -> MetricAvailability<VO2MaxEstimate> {
        .unavailable(reason: reason, guidance: "Check age or HRmax and steady submaximal stage coverage.",
                     methodVersion: MethodVersion.vo2SubmaxLinear)
    }

    public static func estimateFromStages(_ stages: [VO2MaxStagePoint], profile: UserPhysiologyProfile,
        minStages: Int = 3, minHRSpanBPM: Double = 20, maxHRFractionCeiling: Double = 0.85,
        minHRBPM: Double = 110, requireAscendingOrder: Bool = true, isDemo: Bool = false
    ) -> MetricAvailability<VO2MaxEstimate> {
        guard let target = profile.resolvedMaxHeartRate() else { return refused("Missing age or maximum heart rate.") }
        var points: [VO2MaxStagePoint] = []
        for var stage in stages {
            if stage.meanHeartRateBPM > target.bpm * maxHRFractionCeiling {
                if requireAscendingOrder { break }
                continue
            }
            guard stage.speedKmh > 8.04, stage.meanHeartRateBPM >= minHRBPM, stage.meanHeartRateBPM.isFinite,
                  let cost = ACSMMetabolicModel.runningVO2(speedMetersPerSecond: stage.speedKmh / 3.6,
                                                           inclinePercent: stage.inclinePercent) else { continue }
            if requireAscendingOrder, let previous = points.last, cost <= previous.estimatedVO2MLKgMin {
                return refused("Stage workload did not increase strictly.")
            }
            stage.estimatedVO2MLKgMin = cost
            points.append(stage)
        }
        guard points.count >= max(3, minStages) else { return refused("Too few eligible steady stages.") }
        return extrapolate(points, bins: points.map { [$0] }, target: target, minHRSpanBPM: minHRSpanBPM, isDemo: isDemo)
    }

    private static func extrapolate(_ points: [VO2MaxStagePoint], bins: [[VO2MaxStagePoint]],
        target: (bpm: Double, sourceDescription: String, isTeen: Bool), minHRSpanBPM: Double,
        isDemo: Bool) -> MetricAvailability<VO2MaxEstimate> {
        guard bins.count >= 3 else { return refused("Too few distinct steady workloads.") }
        let x = bins.map { $0.map(\.meanHeartRateBPM).runMean! }
        let y = bins.map { $0.map(\.estimatedVO2MLKgMin).runMean! }
        let span = x.max()! - x.min()!
        guard span >= minHRSpanBPM else { return refused("Stage heart rates span too narrow a range.") }
        guard let fit = RunRegression(x, y), fit.slope > 0 else {
            return refused("No positive heart rate to workload relationship.")
        }
        let prediction = fit.intercept + fit.slope * target.bpm
        let n = Double(x.count)
        let leverage = 1 + 1 / n + pow(target.bpm - fit.meanX, 2) / fit.sxx
        let se = sqrt(3.5 * 3.5 + fit.sse / (n - 2) * leverage)
        guard (15...95).contains(prediction), se.isFinite else { return refused("Extrapolation outside model range.") }
        let value = VO2MaxEstimate(vo2MaxMLKgMin: prediction, lowerBoundMLKgMin: prediction - 1.96 * se,
            upperBoundMLKgMin: prediction + 1.96 * se, standardErrorMLKgMin: se, assumedMaxHeartRateBPM: target.bpm,
            maxHeartRateSource: target.sourceDescription, slopeVO2PerBPM: fit.slope, interceptVO2: fit.intercept,
            rSquared: fit.rSquared, heartRateSpanBPM: span, stageCount: bins.count,
            pooledSessionCount: Set(points.map(\.sessionID)).count, stages: points, isTeenExploratory: target.isTeen)
        return .available(value: value, provenance: .experimentalEstimate,
            quality: isDemo ? .syntheticDemo : target.isTeen ? .exploratoryTeen : .good,
            methodVersion: MethodVersion.vo2SubmaxLinear, note: "Experimental extrapolation with approximate uncertainty.")
    }

    public static func extractSteadyStages(from session: MatchedRunSession,
        minStageDurationSeconds: TimeInterval = 150) -> [VO2MaxStagePoint] {
        let data = RunData(session)
        return data.groups(steady: true).compactMap { group in
            let start = group[0].start, end = group.last!.end
            let duration = end.timeIntervalSince(start)
            let tail = start.addingTimeInterval(60)
            guard duration >= minStageDurationSeconds, end > tail,
                  data.coveredSeconds(tail, end) >= 0.6 * (duration - 60),
                  let hr = data.readings(tail, end).map(\.bpm).runMean else { return nil }
            let speed = group.reduce(0) { $0 + $1.meters } / duration
            let grade = group.reduce(0) { $0 + $1.seconds * $1.grade! } / duration
            guard let cost = ACSMMetabolicModel.runningVO2(speedMetersPerSecond: speed, inclinePercent: grade) else { return nil }
            return .init(sessionID: session.id, speedKmh: speed * 3.6, inclinePercent: grade,
                         meanHeartRateBPM: hr, estimatedVO2MLKgMin: cost, durationSeconds: duration)
        }
    }

    public static func estimate(session: MatchedRunSession, profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        var progression: [VO2MaxStagePoint] = []
        for stage in extractSteadyStages(from: session) where stage.speedKmh > 8.04 && stage.meanHeartRateBPM >= 110 {
            if let previous = progression.last, stage.estimatedVO2MLKgMin <= previous.estimatedVO2MLKgMin { break }
            progression.append(stage)
        }
        return estimateFromStages(progression, profile: profile, isDemo: session.isDemo)
    }

    public static func estimateLongitudinal(sessions: [MatchedRunSession], profile: UserPhysiologyProfile,
        windowDays: Int = 28, referenceDate: Date = Date()) -> MetricAvailability<VO2MaxEstimate> {
        guard let target = profile.resolvedMaxHeartRate() else { return refused("Missing age or maximum heart rate.") }
        let recent = sessions.filter { (0...max(0, Double(windowDays) * 86400)).contains(referenceDate.timeIntervalSince($0.startDate)) }
        let stages = recent.flatMap { extractSteadyStages(from: $0) }.filter {
            $0.speedKmh > 8.04 && $0.meanHeartRateBPM >= 110 && $0.meanHeartRateBPM <= target.bpm * 0.85
        }
        let bins = Dictionary(grouping: stages) { $0.estimatedVO2MLKgMin.rounded() }
        let ids = Set(stages.map(\.sessionID))
        return extrapolate(stages, bins: bins.keys.sorted().compactMap { bins[$0] }, target: target,
            minHRSpanBPM: 20, isDemo: recent.contains { $0.isDemo && ids.contains($0.id) })
    }
}
