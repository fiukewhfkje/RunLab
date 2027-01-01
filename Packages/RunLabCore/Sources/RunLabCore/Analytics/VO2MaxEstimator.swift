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
        guard session.isIndoorRun else {
            return refused("RunLab estimates require an indoor run.")
        }
        var progression: [VO2MaxStagePoint] = []
        for stage in extractSteadyStages(from: session) where stage.speedKmh > 8.04 && stage.meanHeartRateBPM >= 110 {
            if let previous = progression.last, stage.estimatedVO2MLKgMin <= previous.estimatedVO2MLKgMin { break }
            progression.append(stage)
        }
        return estimateFromStages(progression, profile: profile, isDemo: session.isDemo)
    }

    private static let minimumRunningSpeed = 1.80
    private static let maxWalkingSpeed = 1.55
    private static let minimumAerobicVO2 = 18.0
    private static let kineticsTauOnSeconds = 38.0
    private static let kineticsTauOffSeconds = 50.0
    private static let driftCoreCapSeconds = 24.0 * 60.0
    private static let terrainTransitionStartGrade = 0.03
    private static let terrainTransitionEndGrade = tan(5.0 * .pi / 180.0)

    private static func minettiWalkCostJPerKgM(gradePercent: Double) -> Double {
        let i = min(0.30, max(-0.15, gradePercent / 100.0))
        return max(1.2, ((((280.5 * i - 58.7) * i - 76.8) * i + 51.9) * i + 19.6) * i + 2.5)
    }

    private static func walkingCost(speed: Double, grade: Double) -> Double {
        let v = speed * 60.0
        if grade >= 0 {
            let g = min(25.0, grade) / 100.0
            return 3.5 + 0.1 * v + 1.8 * v * g
        }
        return 3.5 + (0.1 * v) * (minettiWalkCostJPerKgM(gradePercent: grade) / 2.5)
    }

    static func runningCost(speed: Double, grade: Double) -> Double {
        let flat = 2.209 + 3.1633 * speed * 3.6
        guard grade >= 0 else {
            return 3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)
        }
        let g = min(25.0, grade) / 100.0
        let t = min(1.0, max(0.0, (g - terrainTransitionStartGrade) / (terrainTransitionEndGrade - terrainTransitionStartGrade)))
        let weight = t * t * (3.0 - 2.0 * t)
        let v = speed * 60.0
        let low = flat + 0.9 * v * g
        let high = 3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)
        return low + (high - low) * weight
    }

    /// Dual-gait metabolic demand (mL/kg/min) with Minetti downhill accuracy.
    /// Returns `isAmbiguous = true` for stopped periods and the 3.5–4.0 mph walk/jog crossover.
    private static func metabolicCost(speed: Double, grade: Double) -> (vo2: Double, isAmbiguous: Bool) {
        guard speed.isFinite, speed >= 0.4 else { return (3.5, true) }
        if speed <= maxWalkingSpeed {
            return (walkingCost(speed: speed, grade: grade), false)
        }
        if speed >= minimumRunningSpeed {
            return (runningCost(speed: speed, grade: grade), false)
        }
        let alpha = (speed - maxWalkingSpeed) / (minimumRunningSpeed - maxWalkingSpeed)
        let blended = (1.0 - alpha) * walkingCost(speed: speed, grade: grade)
            + alpha * runningCost(speed: speed, grade: grade)
        return (blended, true)
    }

    private static func activeWindows(_ data: RunData, skipping seconds: Double) -> [TimeIntervalWindow] {
        var remaining = min(seconds, max(0, data.session.activeDurationSeconds - 300))
        return data.windows.compactMap { window in
            let start = window.start.addingTimeInterval(remaining)
            remaining = max(0, remaining - window.duration)
            return start < window.end ? .init(start: start, end: window.end) : nil
        }
    }

    /// Merges Apple Watch `runningSpeed` intervals with `distanceWalkingRunning` intervals
    /// in any gaps so walk warmups, walk breaks, and pauses stay visible to the kinetics filter.
    private static func buildWatchSpeedSpans(workout: HealthKitWorkoutRecord) -> [RunSpan] {
        let selectedPrimary = SourceDeduplicator.selectSingleSourceSamples(
            workout.watchRunningSpeedSamples.filter { $0.end > $0.start && $0.value.isFinite && $0.value >= 0 && $0.value <= 12 },
            preferredSource: workout.source,
            workoutWindow: workout.window
        ).selectedSamples
        let primary = SourceDeduplicator.nonOverlapping(selectedPrimary, cumulative: false)
            .map { RunSpan(start: $0.start, end: $0.end, speed: $0.value, grade: nil) }

        let selectedDistance = SourceDeduplicator.selectSingleSourceSamples(
            workout.watchDistanceSamples.filter { $0.duration >= 0.5 && $0.value.isFinite && $0.value >= 0 },
            preferredSource: workout.source,
            workoutWindow: workout.window
        ).selectedSamples
        let distanceSpans: [RunSpan] = SourceDeduplicator.nonOverlapping(selectedDistance, cumulative: true).compactMap { sample in
            let dt = sample.duration
            guard dt >= 0.5, sample.value.isFinite, sample.value >= 0 else { return nil }
            let speed = sample.value / dt
            guard speed.isFinite, speed <= 12 else { return nil }
            return RunSpan(start: sample.start, end: sample.end, speed: speed, grade: nil)
        }

        if primary.isEmpty { return distanceSpans }
        if distanceSpans.isEmpty { return primary }

        var merged = primary
        var primaryIdx = 0
        for d in distanceSpans {
            var cursor = d.start
            while primaryIdx < primary.count && primary[primaryIdx].end <= cursor {
                primaryIdx += 1
            }
            var scan = primaryIdx
            while scan < primary.count && primary[scan].start < d.end {
                let p = primary[scan]
                if p.start > cursor {
                    merged.append(RunSpan(start: cursor, end: min(p.start, d.end), speed: d.speed, grade: nil))
                }
                cursor = max(cursor, p.end)
                if cursor >= d.end { break }
                scan += 1
            }
            if cursor < d.end {
                merged.append(RunSpan(start: cursor, end: d.end, speed: d.speed, grade: nil))
            }
        }
        return merged.sorted { $0.start < $1.start }
    }

    private static func interpolatedHeartRate(
        at time: Date,
        hearts: [HeartRateSample],
        cursor: inout Int,
        maxGapSeconds: Double = 15.0
    ) -> Double? {
        guard !hearts.isEmpty else { return nil }
        while cursor + 1 < hearts.count && hearts[cursor + 1].timestamp <= time {
            cursor += 1
        }
        let current = hearts[cursor]
        if current.timestamp > time {
            return current.timestamp.timeIntervalSince(time) <= maxGapSeconds ? current.bpm : nil
        }
        let dtSinceCurrent = time.timeIntervalSince(current.timestamp)
        if cursor + 1 < hearts.count {
            let next = hearts[cursor + 1]
            let gap = next.timestamp.timeIntervalSince(current.timestamp)
            if gap > 0, gap <= maxGapSeconds {
                let frac = dtSinceCurrent / gap
                return current.bpm + (next.bpm - current.bpm) * frac
            }
            if dtSinceCurrent <= maxGapSeconds / 2.0 { return current.bpm }
            let dtToNext = next.timestamp.timeIntervalSince(time)
            return dtToNext <= maxGapSeconds / 2.0 ? next.bpm : nil
        }
        return dtSinceCurrent <= maxGapSeconds ? current.bpm : nil
    }

    private static func dynamicKineticsEstimate(
        data: RunData,
        spans: [RunSpan],
        rhr: Double,
        hrMax: Double
    ) -> (vo2Max: Double, meanVO2R: Double, meanHRR: Double)? {
        guard !data.windows.isEmpty, !data.hearts.isEmpty else { return nil }

        let fallbackGrade = data.grade ?? 0
        let totalActive = data.session.activeDurationSeconds
        let skipSeconds = min(120, max(60, totalActive - 240))

        var missingSpeedSeconds = 0.0
        var vo2Eff = 3.5
        var elapsedActive = 0.0
        var aerobicSeconds = 0.0
        var spanIndex = 0
        var hrCursor = 0
        var previousWindowEnd: Date?

        var samples: [(weight: Double, vo2R: Double, hrr: Double, pointVO2: Double)] = []
        samples.reserveCapacity(min(3600, Int(totalActive)))

        for window in data.windows {
            if let prevEnd = previousWindowEnd {
                let pauseGap = window.start.timeIntervalSince(prevEnd)
                if pauseGap > 0 {
                    vo2Eff = 3.5 + (vo2Eff - 3.5) * exp(-pauseGap / kineticsTauOffSeconds)
                }
            }
            previousWindowEnd = window.end

            let steps = Int(ceil(window.duration))
            for step in 0..<steps {
                let tStart = window.start.addingTimeInterval(Double(step))
                let tEnd = min(window.end, tStart.addingTimeInterval(1.0))
                let dt = tEnd.timeIntervalSince(tStart)
                guard dt > 0 else { continue }
                let tMid = tStart.addingTimeInterval(dt * 0.5)

                while spanIndex < spans.count && spans[spanIndex].end <= tMid {
                    spanIndex += 1
                }
                let activeSpan: RunSpan? = (spanIndex < spans.count && spans[spanIndex].start <= tMid)
                    ? spans[spanIndex]
                    : nil

                missingSpeedSeconds = activeSpan == nil ? missingSpeedSeconds + dt : 0
                guard missingSpeedSeconds <= 30 else { return nil }
                let speed = activeSpan?.speed ?? 0
                let grade = activeSpan?.grade ?? fallbackGrade
                let (rawCost, isAmbiguous) = metabolicCost(speed: speed, grade: grade)

                let tau = rawCost >= vo2Eff ? kineticsTauOnSeconds : kineticsTauOffSeconds
                vo2Eff += (rawCost - vo2Eff) * (1.0 - exp(-dt / tau))
                elapsedActive += dt

                guard elapsedActive > skipSeconds else { continue }
                guard !isAmbiguous, speed >= 0.5 else { continue }
                guard let hr = interpolatedHeartRate(at: tMid, hearts: data.hearts, cursor: &hrCursor) else { continue }

                let hrr = (hr - rhr) / (hrMax - rhr)
                let transientGap = abs(rawCost - vo2Eff)
                guard rawCost >= minimumAerobicVO2,
                      vo2Eff >= minimumAerobicVO2,
                      (0.35...0.92).contains(hrr),
                      transientGap <= 14.0 else { continue }

                aerobicSeconds += dt
                let wDrift = aerobicSeconds <= driftCoreCapSeconds
                    ? 1.0
                    : exp(-((aerobicSeconds - driftCoreCapSeconds) / 60.0) / 15.0)
                let wSteady = 1.0 / (1.0 + pow(transientGap / 6.0, 2))
                let weight = dt * wDrift * wSteady
                let pointVO2 = 3.5 + (vo2Eff - 3.5) / hrr
                if (18.0...95.0).contains(pointVO2), pointVO2.isFinite {
                    samples.append((weight, vo2Eff - 3.5, hrr, pointVO2))
                }
            }
        }

        guard aerobicSeconds >= 180, samples.count >= 180 else { return nil }

        // Weighted median + Huber reweighting protects against optical wrist HR cadence-lock spikes.
        let sortedByVO2 = samples.sorted { $0.pointVO2 < $1.pointVO2 }
        let totalWeight = sortedByVO2.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else { return nil }
        var cumulative = 0.0
        var weightedMedian = sortedByVO2[sortedByVO2.count / 2].pointVO2
        for item in sortedByVO2 {
            cumulative += item.weight
            if cumulative >= totalWeight * 0.5 {
                weightedMedian = item.pointVO2
                break
            }
        }

        var wVO2R = 0.0
        var wHRR = 0.0
        var wSum = 0.0
        for item in samples {
            let dev = abs(item.pointVO2 - weightedMedian)
            let huber = dev <= 4.0 ? 1.0 : pow(4.0 / dev, 2)
            let effWeight = item.weight * huber
            wVO2R += effWeight * item.vo2R
            wHRR += effWeight * item.hrr
            wSum += effWeight
        }

        guard wSum >= 80 else { return nil }
        let meanVO2R = wVO2R / wSum
        let meanHRR = wHRR / wSum
        guard (0.35...0.92).contains(meanHRR) else { return nil }
        let vo2Max = 3.5 + meanVO2R / meanHRR
        guard (20.0...90.0).contains(vo2Max), vo2Max.isFinite else { return nil }
        return (vo2Max, meanVO2R, meanHRR)
    }

    static func displayEstimate(data: RunData, profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        let session = data.session
        guard session.isIndoorRun, let workout = session.healthKitWorkout else {
            return refused("Requires an indoor run with heart rate.")
        }
        let staged = estimate(session: session, profile: profile)
        if staged.isAvailable { return staged }

        let spans: [RunSpan]
        let expectedDistance: Double?
        if session.treadmillSession != nil {
            spans = data.spans
            expectedDistance = nil
            guard spans.allSatisfy({ $0.speed <= 0.5 || $0.grade != nil }) else {
                return refused("Missing treadmill incline.")
            }
        } else {
            guard workout.hasMatchingMachineDuration,
                  let ascent = workout.elevationAscendedMeters,
                  let distance = workout.watchTotalDistanceMeters, distance.isFinite, distance > 0 else {
                return refused("Missing treadmill workload.")
            }
            if ascent != 0 {
                guard let grade = data.grade, grade <= 1.5 else {
                    return refused("Needs a recorded incline history.")
                }
            }
            spans = buildWatchSpeedSpans(workout: workout)
            expectedDistance = distance
            guard spans.allSatisfy({ $0.seconds <= 30 }) else { return refused("Insufficient speed resolution.") }
        }
        var covered = 0.0
        var meters = 0.0
        for span in spans {
            let interval = TimeIntervalWindow(start: span.start, end: span.end)
            let seconds = data.windows.reduce(0.0) { $0 + $1.overlapDuration(with: interval) }
            covered += seconds
            meters += seconds * span.speed
        }
        if let distance = expectedDistance, abs(meters - distance) > 0.05 * distance {
            return refused("Inconsistent speed and distance.")
        }
        guard !spans.isEmpty, covered >= 0.9 * session.activeDurationSeconds, data.coverage >= 0.6 else {
            return refused("Insufficient speed or heart rate coverage.")
        }
        let candidate = fallbackEstimate(data: data, spans: spans, profile: profile)
        guard expectedDistance != nil, workout.elevationAscendedMeters != 0, let estimate = candidate.value else {
            return candidate
        }
        let levelSpans = spans.map { RunSpan(start: $0.start, end: $0.end, speed: $0.speed, grade: 0) }
        guard let level = fallbackEstimate(data: data, spans: levelSpans, profile: profile).value,
              abs(estimate.vo2MaxMLKgMin - level.vo2MaxMLKgMin) <= 0.05 * level.vo2MaxMLKgMin else {
            return refused("Estimate depends too much on assumed incline.")
        }
        return candidate
    }

    public static func estimateSingleRun(session: MatchedRunSession, profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        guard session.isIndoorRun else {
            return refused("RunLab estimates require an indoor run.")
        }
        let multi = estimate(session: session, profile: profile)
        if multi.isAvailable { return multi }

        let data = RunData(session)
        let spans: [RunSpan]
        if !data.spans.isEmpty {
            spans = data.spans
        } else if let workout = session.healthKitWorkout {
            spans = buildWatchSpeedSpans(workout: workout)
        } else {
            spans = []
        }

        return fallbackEstimate(data: data, spans: spans, profile: profile)
    }

    private static func fallbackEstimate(data: RunData, spans: [RunSpan], profile: UserPhysiologyProfile) -> MetricAvailability<VO2MaxEstimate> {
        let session = data.session
        guard let target = profile.resolvedMaxHeartRate() else { return refused("Add age in Settings") }
        let duration = session.activeDurationSeconds
        guard duration.isFinite, duration >= 240 else { return refused("Needs 4+ min") }
        let rhr = min(100, max(35, profile.restingHeartRateBPM ?? 60))
        guard target.bpm > rhr + 20 else { return refused("Check HR in Settings") }

        let vo2Max: Double
        let slope: Double
        let methodVersion: String

        if !spans.isEmpty {
            guard let result = dynamicKineticsEstimate(data: data, spans: spans, rhr: rhr, hrMax: target.bpm) else {
                return refused("Needs 3 min steady aerobic effort")
            }
            vo2Max = result.vo2Max
            slope = result.meanVO2R / (result.meanHRR * (target.bpm - rhr))
            methodVersion = "vo2_dynamic_kinetics_v4"
        } else {
            guard duration >= 300 else { return refused("Needs 5+ min") }
            guard let distance = data.distance ?? session.primaryDistanceMeters?.value,
                  distance.isFinite, distance > 0 else { return refused("Needs distance") }
            let speed = distance / duration
            let grade = data.grade ?? 0
            let (cost, isAmbiguous) = metabolicCost(speed: speed, grade: grade)
            guard !isAmbiguous, cost >= minimumAerobicVO2 else {
                return refused("Needs running pace or steep incline")
            }
            let readings = activeWindows(data, skipping: 60).flatMap { data.readings($0.start, $0.end) }
            guard readings.count >= 10, let avgHR = readings.map(\.bpm).runMean else { return refused("Needs heart rate") }
            let hrr = (avgHR - rhr) / (target.bpm - rhr)
            guard (0.35...0.92).contains(hrr) else { return refused("HR outside range") }
            vo2Max = 3.5 + (cost - 3.5) / hrr
            guard (20.0...90.0).contains(vo2Max), vo2Max.isFinite else { return refused("Estimate out of range") }
            slope = (cost - 3.5) / (avgHR - rhr)
            methodVersion = "vo2_steady_hrr_v3"
        }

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
            methodVersion: methodVersion, note: "Experimental single-run estimate with approximate uncertainty.")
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
        let recent = sessions.filter { $0.isIndoorRun && (0...max(0, Double(windowDays) * 86400)).contains(referenceDate.timeIntervalSince($0.startDate)) }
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
