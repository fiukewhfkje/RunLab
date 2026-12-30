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

public enum VO2MechanisticModel: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case acsmTanaka = "acsm_tanaka"
    case legerMercierNes = "leger_mercier_nes"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .acsmTanaka: "ACSM + Tanaka (Flat & Incline)"
        case .legerMercierNes: "Léger–Mercier + Nes (Flat Only)"
        }
    }
}

public enum VO2MaxEstimator: Sendable {
    private static let legerMercierNesMethodVersion = "vo2_submax_leger_mercier_nes_v1"

    private static func refused(_ reason: String, methodVersion: String = MethodVersion.vo2SubmaxLinear) -> MetricAvailability<VO2MaxEstimate> {
        .unavailable(reason: reason, guidance: "Check age or HRmax and steady submaximal stage coverage.",
                     methodVersion: methodVersion)
    }

    private static func resolveNesMaxHeartRate(profile: UserPhysiologyProfile) -> (bpm: Double, sourceDescription: String, isTeen: Bool)? {
        let teen = (profile.ageYears ?? 99) < 18
        if let custom = profile.customMaxHeartRateBPM, custom >= 130, custom <= 230 {
            return (custom, "User-entered HRmax", teen)
        }
        if let age = profile.ageYears, age >= 10, age <= 95 {
            let nes = 211.0 - 0.64 * Double(age)
            return (nes, "Nes estimate (211 − 0.64 × age)", teen)
        }
        return nil
    }

    private static func median(_ sorted: [Double]) -> Double {
        let count = sorted.count
        guard count > 0 else { return 0 }
        let mid = count / 2
        if count % 2 == 1 { return sorted[mid] }
        return 0.5 * (sorted[mid - 1] + sorted[mid])
    }

    /// Leave-one-out OLS outlier screen for optical wrist-HR cadence-lock glitches on >= 4 stages.
    /// Drops at most 1 stage when `|r_i| > 4.5 mL/kg/min`, `|r_i| > 3.0 * median(|r_remaining|)`,
    /// and dropping it keeps `>= 3` stages, `>= 20 bpm` HR span, and positive slope.
    public static func screenOpticalHROutlier(_ stages: [VO2MaxStagePoint]) -> (kept: [VO2MaxStagePoint], droppedCount: Int) {
        guard stages.count >= 4,
              stages.allSatisfy({ $0.meanHeartRateBPM.isFinite && $0.estimatedVO2MLKgMin.isFinite }) else {
            return (stages, 0)
        }

        var bestIndex: Int?
        var bestResidual = -Double.infinity
        var bestRemainingSSE = Double.infinity

        for candidate in stages.indices {
            var remX: [Double] = []
            var remY: [Double] = []
            remX.reserveCapacity(stages.count - 1)
            remY.reserveCapacity(stages.count - 1)
            for idx in stages.indices where idx != candidate {
                remX.append(stages[idx].meanHeartRateBPM)
                remY.append(stages[idx].estimatedVO2MLKgMin)
            }
            guard remX.count >= 3,
                  let minHR = remX.min(), let maxHR = remX.max(),
                  maxHR - minHR >= 20,
                  let fit = RunRegression(remX, remY),
                  fit.slope > 0 else { continue }

            let residual = abs(stages[candidate].estimatedVO2MLKgMin - (fit.intercept + fit.slope * stages[candidate].meanHeartRateBPM))
            let remainingAbsResiduals = zip(remX, remY)
                .map { abs($0.1 - (fit.intercept + fit.slope * $0.0)) }
                .sorted()
            let scale = median(remainingAbsResiduals)

            guard residual > 4.5, residual > 3.0 * scale else { continue }

            if residual > bestResidual || (abs(residual - bestResidual) < 1e-9 && fit.sse < bestRemainingSSE) {
                bestIndex = candidate
                bestResidual = residual
                bestRemainingSSE = fit.sse
            }
        }

        guard let dropIdx = bestIndex else { return (stages, 0) }
        var kept = stages
        kept.remove(at: dropIdx)
        return (kept, 1)
    }

    public static func estimateFromStages(_ stages: [VO2MaxStagePoint], profile: UserPhysiologyProfile,
        minStages: Int = 3, minHRSpanBPM: Double = 20, maxHRFractionCeiling: Double = 0.85,
        minHRBPM: Double = 110, requireAscendingOrder: Bool = true, isDemo: Bool = false,
        screenOutliers: Bool = false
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
        let required = max(3, minStages)
        guard points.count >= required else { return refused("Too few eligible steady stages.") }
        var note = "Experimental extrapolation with approximate uncertainty."
        if screenOutliers, points.count >= 4 {
            let screened = screenOpticalHROutlier(points)
            if screened.droppedCount > 0, screened.kept.count >= required {
                points = screened.kept
                note = "Experimental extrapolation with approximate uncertainty (screened \(screened.droppedCount) optical-HR outlier stage)."
            }
        }
        return extrapolate(points, bins: points.map { [$0] }, target: target, minHRSpanBPM: minHRSpanBPM,
            isDemo: isDemo, methodVersion: MethodVersion.vo2SubmaxLinear, note: note)
    }

    public static func estimateFlatLegerMercierNes(
        from stages: [VO2MaxStagePoint],
        profile: UserPhysiologyProfile,
        isDemo: Bool = false
    ) -> MetricAvailability<VO2MaxEstimate> {
        guard let target = resolveNesMaxHeartRate(profile: profile) else {
            return refused("Missing age or maximum heart rate.", methodVersion: legerMercierNesMethodVersion)
        }
        if stages.contains(where: { !$0.inclinePercent.isFinite || abs($0.inclinePercent) > 0.5 }) {
            return refused(
                "Léger–Mercier flat-only model requires all stages within ±0.5% grade.",
                methodVersion: legerMercierNesMethodVersion
            )
        }
        var points: [VO2MaxStagePoint] = []
        for var stage in stages {
            if stage.meanHeartRateBPM > target.bpm * 0.85 { break }
            guard stage.speedKmh > 8.04, stage.speedKmh.isFinite,
                  stage.meanHeartRateBPM >= 110, stage.meanHeartRateBPM.isFinite else { continue }
            let cost = 2.209 + 3.1633 * stage.speedKmh
            guard cost.isFinite else { continue }
            if let previous = points.last, cost <= previous.estimatedVO2MLKgMin {
                return refused("Stage workload did not increase strictly.", methodVersion: legerMercierNesMethodVersion)
            }
            stage.estimatedVO2MLKgMin = cost
            points.append(stage)
        }
        guard points.count >= 3 else {
            return refused("Too few eligible steady flat stages.", methodVersion: legerMercierNesMethodVersion)
        }
        return extrapolate(
            points,
            bins: points.map { [$0] },
            target: target,
            minHRSpanBPM: 20,
            isDemo: isDemo,
            methodVersion: legerMercierNesMethodVersion,
            note: "Experimental flat-only Léger–Mercier (1984) + Nes HRmax extrapolation with approximate uncertainty."
        )
    }

    public static func estimateFlatLegerMercierNes(
        session: MatchedRunSession,
        profile: UserPhysiologyProfile
    ) -> MetricAvailability<VO2MaxEstimate> {
        let extracted = extractSteadyStages(from: session)
        if extracted.contains(where: { !$0.inclinePercent.isFinite || abs($0.inclinePercent) > 0.5 }) {
            return refused(
                "Léger–Mercier flat-only model requires all stages within ±0.5% grade.",
                methodVersion: legerMercierNesMethodVersion
            )
        }
        var progression: [VO2MaxStagePoint] = []
        for stage in extracted where stage.speedKmh > 8.04 && stage.meanHeartRateBPM >= 110 {
            if let previous = progression.last, stage.speedKmh <= previous.speedKmh { break }
            progression.append(stage)
        }
        return estimateFlatLegerMercierNes(from: progression, profile: profile, isDemo: session.isDemo)
    }

    private static func extrapolate(_ points: [VO2MaxStagePoint], bins: [[VO2MaxStagePoint]],
        target: (bpm: Double, sourceDescription: String, isTeen: Bool), minHRSpanBPM: Double,
        isDemo: Bool, methodVersion: String = MethodVersion.vo2SubmaxLinear,
        note: String = "Experimental extrapolation with approximate uncertainty."
    ) -> MetricAvailability<VO2MaxEstimate> {
        guard bins.count >= 3 else { return refused("Too few distinct steady workloads.", methodVersion: methodVersion) }
        let x = bins.map { $0.map(\.meanHeartRateBPM).runMean! }
        let y = bins.map { $0.map(\.estimatedVO2MLKgMin).runMean! }
        let span = x.max()! - x.min()!
        guard span >= minHRSpanBPM else { return refused("Stage heart rates span too narrow a range.", methodVersion: methodVersion) }
        guard let fit = RunRegression(x, y), fit.slope > 0 else {
            return refused("No positive heart rate to workload relationship.", methodVersion: methodVersion)
        }
        let prediction = fit.intercept + fit.slope * target.bpm
        let n = Double(x.count)
        let leverage = 1 + 1 / n + pow(target.bpm - fit.meanX, 2) / fit.sxx
        let se = sqrt(3.5 * 3.5 + fit.sse / (n - 2) * leverage)
        guard (15...95).contains(prediction), se.isFinite else {
            return refused("Extrapolation outside model range.", methodVersion: methodVersion)
        }
        let value = VO2MaxEstimate(vo2MaxMLKgMin: prediction, lowerBoundMLKgMin: prediction - 1.96 * se,
            upperBoundMLKgMin: prediction + 1.96 * se, standardErrorMLKgMin: se, assumedMaxHeartRateBPM: target.bpm,
            maxHeartRateSource: target.sourceDescription, slopeVO2PerBPM: fit.slope, interceptVO2: fit.intercept,
            rSquared: fit.rSquared, heartRateSpanBPM: span, stageCount: bins.count,
            pooledSessionCount: Set(points.map(\.sessionID)).count, stages: points, isTeenExploratory: target.isTeen)
        return .available(value: value, provenance: .experimentalEstimate,
            quality: isDemo ? .syntheticDemo : target.isTeen ? .exploratoryTeen : .good,
            methodVersion: methodVersion, note: note)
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

    private static let minimumRunningSpeed = 1.8

    private static func runningCost(speed: Double, grade: Double) -> Double {
        let metersPerMinute = speed * 60
        let fraction = min(20, max(-5, grade)) / 100
        return 3.5 + 0.2 * metersPerMinute + 0.9 * metersPerMinute * fraction
    }

    private static func activeWindows(_ data: RunData, skipping seconds: Double) -> [TimeIntervalWindow] {
        var remaining = data.session.activeDurationSeconds >= 360 ? seconds : 0
        return data.windows.compactMap { window in
            let start = window.start.addingTimeInterval(remaining)
            remaining = max(0, remaining - window.duration)
            return start < window.end ? .init(start: start, end: window.end) : nil
        }
    }

    private static func pairedRunningMeans(_ data: RunData, spans: [RunSpan]) -> (cost: Double, bpm: Double)? {
        var seconds = 0.0, oxygen = 0.0, weightedBPM = 0.0
        let fallbackGrade = data.grade ?? 0
        for window in activeWindows(data, skipping: 120) {
            let start = window.start
            var running: [RunSpan] = []
            var through = start
            for span in spans where span.end > through && span.start < window.end {
                let left = max(through, span.start)
                through = min(window.end, span.end)
                guard through > left, span.speed.isFinite, span.speed >= minimumRunningSpeed else { continue }
                running.append(.init(start: left, end: through, speed: span.speed, grade: span.grade))
            }
            var index = 0
            let readings = data.readings(start, window.end).filter { hr in
                while index < running.count && running[index].end <= hr.timestamp { index += 1 }
                return index < running.count && running[index].start <= hr.timestamp
            }
            index = 0
            var previousEnd = start
            for (i, hr) in readings.enumerated() {
                let left = max(previousEnd, hr.timestamp.addingTimeInterval(-15))
                var right = hr.timestamp.addingTimeInterval(15)
                if i + 1 < readings.count {
                    let gap = readings[i + 1].timestamp.timeIntervalSince(hr.timestamp)
                    right = min(right, hr.timestamp.addingTimeInterval(gap / 2))
                }
                previousEnd = right
                while index < running.count && running[index].start < right {
                    let span = running[index]
                    let duration = min(span.end, right).timeIntervalSince(max(span.start, left))
                    if duration > 0 {
                        seconds += duration
                        oxygen += duration * runningCost(speed: span.speed, grade: span.grade ?? fallbackGrade)
                        weightedBPM += duration * hr.bpm
                    }
                    if span.end > right { break }
                    index += 1
                }
            }
        }
        guard seconds >= 180 else { return nil }
        return (oxygen / seconds, weightedBPM / seconds)
    }

    public static func estimateSingleRun(session: MatchedRunSession, profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        let multi = estimate(session: session, profile: profile)
        if multi.isAvailable { return multi }

        guard let target = profile.resolvedMaxHeartRate() else { return refused("Add age in Settings") }
        let duration = session.activeDurationSeconds
        guard duration.isFinite, duration >= 300 else { return refused("Needs 5+ min") }
        let data = RunData(session)
        let watchSpeeds = session.healthKitWorkout?.watchRunningSpeedSamples ?? []
        let cost: Double, avgHR: Double
        if !data.spans.isEmpty || !watchSpeeds.isEmpty {
            let spans = data.spans.isEmpty ? watchSpeeds.sorted { $0.start < $1.start }.map {
                RunSpan(start: $0.start, end: $0.end, speed: $0.value, grade: nil)
            } : data.spans
            guard spans.contains(where: { $0.speed >= minimumRunningSpeed }) else {
                return refused("Needs running pace")
            }
            guard let paired = pairedRunningMeans(data, spans: spans) else {
                return refused("Needs 3 min of running with heart rate")
            }
            cost = paired.cost
            avgHR = paired.bpm
        } else {
            guard let distance = data.distance ?? session.primaryDistanceMeters?.value,
                  distance.isFinite, distance > 0 else { return refused("Needs distance") }
            let speed = distance / duration
            guard speed >= minimumRunningSpeed else { return refused("Needs running pace") }
            cost = runningCost(speed: speed, grade: data.grade ?? 0)
            let readings = activeWindows(data, skipping: 60).flatMap { data.readings($0.start, $0.end) }
            guard readings.count >= 10, let mean = readings.map(\.bpm).runMean else { return refused("Needs heart rate") }
            avgHR = mean
        }

        let rhr = min(100, max(35, profile.restingHeartRateBPM ?? 60))
        guard target.bpm > rhr + 20 else { return refused("Check HR in Settings") }
        let hrr = (avgHR - rhr) / (target.bpm - rhr)
        guard hrr >= 0.35, hrr <= 0.96 else { return refused("HR outside range") }
        let vo2Max = 3.5 + (cost - 3.5) / hrr
        guard (20...90).contains(vo2Max), vo2Max.isFinite else { return refused("Estimate out of range") }

        let slope = (cost - 3.5) / (avgHR - rhr)
        let standardError = 5.0
        let value = VO2MaxEstimate(vo2MaxMLKgMin: vo2Max,
            lowerBoundMLKgMin: max(15, vo2Max - 1.96 * standardError),
            upperBoundMLKgMin: min(95, vo2Max + 1.96 * standardError),
            standardErrorMLKgMin: standardError, assumedMaxHeartRateBPM: target.bpm,
            maxHeartRateSource: target.sourceDescription, slopeVO2PerBPM: slope, interceptVO2: 3.5 - slope * rhr,
            rSquared: 0, heartRateSpanBPM: 0, stageCount: 1, pooledSessionCount: 1, stages: [],
            isTeenExploratory: target.isTeen)
        return .available(value: value, provenance: .experimentalEstimate,
            quality: session.isDemo ? .syntheticDemo : target.isTeen ? .exploratoryTeen : .good,
            methodVersion: "vo2_steady_hrr_v2", note: "Experimental single-run estimate with approximate uncertainty.")
    }

    public static func estimateRobust(session: MatchedRunSession, profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        var progression: [VO2MaxStagePoint] = []
        for stage in extractSteadyStages(from: session) where stage.speedKmh > 8.04 && stage.meanHeartRateBPM >= 110 {
            if let previous = progression.last, stage.estimatedVO2MLKgMin <= previous.estimatedVO2MLKgMin { break }
            progression.append(stage)
        }
        return estimateFromStages(progression, profile: profile, isDemo: session.isDemo, screenOutliers: true)
    }

    public static func estimateLongitudinal(sessions: [MatchedRunSession], profile: UserPhysiologyProfile,
        windowDays: Int = 28, referenceDate: Date = Date()) -> MetricAvailability<VO2MaxEstimate> {
        guard let target = profile.resolvedMaxHeartRate() else { return refused("Missing age or maximum heart rate.") }
        let recent = sessions.filter { (0...max(0, Double(windowDays) * 86400)).contains(referenceDate.timeIntervalSince($0.startDate)) }
        var stages = recent.flatMap { extractSteadyStages(from: $0) }.filter {
            $0.speedKmh > 8.04 && $0.meanHeartRateBPM >= 110 && $0.meanHeartRateBPM <= target.bpm * 0.85
        }
        var note = "Experimental extrapolation with approximate uncertainty."
        if stages.count >= 4 {
            let screened = screenOpticalHROutlier(stages)
            if screened.droppedCount > 0 {
                let candidateBins = Dictionary(grouping: screened.kept) { $0.estimatedVO2MLKgMin.rounded() }
                if candidateBins.count >= 3 {
                    stages = screened.kept
                    note = "Experimental extrapolation with approximate uncertainty (screened \(screened.droppedCount) optical-HR outlier stage)."
                }
            }
        }
        let bins = Dictionary(grouping: stages) { $0.estimatedVO2MLKgMin.rounded() }
        let ids = Set(stages.map(\.sessionID))
        return extrapolate(stages, bins: bins.keys.sorted().compactMap { bins[$0] }, target: target,
            minHRSpanBPM: 20, isDemo: recent.contains { $0.isDemo && ids.contains($0.id) }, note: note)
    }
}
