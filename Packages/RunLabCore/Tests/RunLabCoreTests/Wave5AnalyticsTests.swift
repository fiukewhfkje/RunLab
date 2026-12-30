import Foundation
import Testing
@testable import RunLabCore

@Suite("Wave 5 Analytics")
struct Wave5AnalyticsTests {
    private let baseDate = Date(timeIntervalSince1970: 1_735_000_000)

    private func makeSession(
        id: UUID = UUID(),
        duration: Int = 900,
        speed: (Int) -> Double,
        grade: (Int) -> Double? = { _ in 0 },
        hr: (Int) -> Double? = { _ in 145 },
        watchDistanceFactor: Double = 0.96,
        cadenceSPM: Double? = 172,
        includeHeartRate: Bool = true
    ) -> MatchedRunSession {
        let end = baseDate.addingTimeInterval(Double(duration))
        var samples: [TreadmillSample] = []
        var readings: [HeartRateSample] = []
        var distance = 0.0
        for t in stride(from: 0, through: duration, by: 5) {
            let time = baseDate.addingTimeInterval(Double(t))
            let s = speed(t)
            samples.append(TreadmillSample(
                timestamp: time,
                elapsedMonotonicSeconds: Double(t),
                speedMetersPerSecond: s,
                inclinePercent: grade(t),
                cumulativeDistanceMeters: distance
            ))
            if t < duration { distance += s * 5 }
            if includeHeartRate, let bpm = hr(t) {
                readings.append(HeartRateSample(timestamp: time, bpm: bpm))
            }
        }
        let watchSource = SampleSourceMetadata(
            sourceName: "Apple Watch",
            bundleIdentifier: "com.apple.health.workout",
            deviceModel: "Watch",
            isWatch: true
        )
        let steps: [QuantityIntervalSample]
        if let cadenceSPM {
            let totalSteps = cadenceSPM * (Double(duration) / 60.0)
            steps = [QuantityIntervalSample(start: baseDate, end: end, value: totalSteps, source: watchSource)]
        } else {
            steps = []
        }
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: end,
            source: watchSource,
            watchTotalDistanceMeters: distance * watchDistanceFactor,
            heartRateSamples: readings,
            stepCountSamples: steps
        )
        let belt = TreadmillSessionRecord(
            startDate: baseDate,
            endDate: end,
            captureMode: .ftmsLive,
            samples: samples,
            totalDistanceMeters: distance
        )
        return MatchedRunSession(id: id, healthKitWorkout: watch, treadmillSession: belt)
    }

    private func makeLinearStages(
        speedsKmh: [Double],
        inclinePercent: Double = 0,
        hrForSpeed: (Double) -> Double
    ) -> [VO2MaxStagePoint] {
        let sessionID = UUID()
        return speedsKmh.map { speed in
            let hr = hrForSpeed(speed)
            let vo2 = ACSMMetabolicModel.runningVO2(speedMetersPerSecond: speed / 3.6, inclinePercent: inclinePercent) ?? 0
            return VO2MaxStagePoint(
                sessionID: sessionID,
                speedKmh: speed,
                inclinePercent: inclinePercent,
                meanHeartRateBPM: hr,
                estimatedVO2MLKgMin: vo2,
                durationSeconds: 180
            )
        }
    }

    @Test func legerMercierNesExactFormulaAndNesHRMax() throws {
        let profile = UserPhysiologyProfile(ageYears: 30)
        let expectedHRMax = 211.0 - 0.64 * 30.0
        let speeds: [Double] = [9.0, 10.5, 12.0, 13.5]
        let hrs: [Double] = [122.0, 134.0, 146.0, 158.0]
        let sessionID = UUID()
        let stages = zip(speeds, hrs).map { speed, hr in
            VO2MaxStagePoint(
                sessionID: sessionID,
                speedKmh: speed,
                inclinePercent: 0.0,
                meanHeartRateBPM: hr,
                estimatedVO2MLKgMin: 0,
                durationSeconds: 180
            )
        }

        let result = VO2MaxEstimator.estimateFlatLegerMercierNes(from: stages, profile: profile)
        let estimate = try #require(result.value)

        let expectedVO2s = speeds.map { 2.209 + 3.1633 * $0 }
        let expectedSlope = (expectedVO2s[3] - expectedVO2s[0]) / (hrs[3] - hrs[0])
        let expectedIntercept = expectedVO2s[0] - expectedSlope * hrs[0]
        let expectedPrediction = expectedIntercept + expectedSlope * expectedHRMax

        #expect(abs(estimate.assumedMaxHeartRateBPM - expectedHRMax) < 1e-9)
        #expect(estimate.maxHeartRateSource.contains("Nes"))
        #expect(abs(estimate.slopeVO2PerBPM - expectedSlope) < 1e-9)
        #expect(abs(estimate.interceptVO2 - expectedIntercept) < 1e-9)
        #expect(abs(estimate.vo2MaxMLKgMin - expectedPrediction) < 1e-9)
        #expect(estimate.standardErrorMLKgMin >= 3.5)
        #expect(!estimate.isTeenExploratory)
        #expect(estimate.stages.count == 4)
        for (stage, expectedVO2) in zip(estimate.stages, expectedVO2s) {
            #expect(abs(stage.estimatedVO2MLKgMin - expectedVO2) < 1e-9)
        }
    }

    @Test func legerMercierNesRefusesInclineAndRespectsCustomHRMaxAndTeenFlag() throws {
        let teenProfile = UserPhysiologyProfile(ageYears: 16)
        let flatStages = makeLinearStages(speedsKmh: [9, 10.5, 12], inclinePercent: 0.5) { 120 + ($0 - 9) * 10 }
        let flatEstimate = try #require(VO2MaxEstimator.estimateFlatLegerMercierNes(from: flatStages, profile: teenProfile).value)
        #expect(flatEstimate.isTeenExploratory)
        #expect(abs(flatEstimate.assumedMaxHeartRateBPM - (211.0 - 0.64 * 16.0)) < 1e-9)

        var inclinedStages = flatStages
        inclinedStages[1].inclinePercent = 0.6
        #expect(!VO2MaxEstimator.estimateFlatLegerMercierNes(from: inclinedStages, profile: teenProfile).isAvailable)

        let negativeInclineStages = makeLinearStages(speedsKmh: [9, 10.5, 12], inclinePercent: 0.0) { 120 + ($0 - 9) * 10 }
            .enumerated()
            .map { idx, point in
                var copy = point
                if idx == 2 { copy.inclinePercent = -0.8 }
                return copy
            }
        #expect(!VO2MaxEstimator.estimateFlatLegerMercierNes(from: negativeInclineStages, profile: teenProfile).isAvailable)

        let customProfile = UserPhysiologyProfile(ageYears: 30, customMaxHeartRateBPM: 196)
        let customEstimate = try #require(VO2MaxEstimator.estimateFlatLegerMercierNes(from: flatStages, profile: customProfile).value)
        #expect(abs(customEstimate.assumedMaxHeartRateBPM - 196.0) < 1e-9)
        #expect(customEstimate.maxHeartRateSource == "User-entered HRmax")

        let inclinedSession = makeSession(
            duration: 900,
            speed: { t in t < 300 ? 9.0 / 3.6 : (t < 600 ? 10.5 / 3.6 : 12.0 / 3.6) },
            grade: { _ in 1.5 },
            hr: { t in t < 300 ? 125 : (t < 600 ? 138 : 151) }
        )
        #expect(!VO2MaxEstimator.estimateFlatLegerMercierNes(session: inclinedSession, profile: customProfile).isAvailable)
    }

    @Test func screenOpticalHROutlierDropsSingleSpikeAndPreservesCleanRuns() throws {
        // 5-stage clean run with exact linear relationship (10 bpm per 1 km/h -> 3.33 mL/kg/min)
        let cleanFive = makeLinearStages(speedsKmh: [9, 10, 11, 12, 13]) { 125 + ($0 - 9) * 10 }
        let cleanFiveResult = VO2MaxEstimator.screenOpticalHROutlier(cleanFive)
        #expect(cleanFiveResult.droppedCount == 0)
        #expect(cleanFiveResult.kept == cleanFive)

        // 3-stage run must never be dropped even with noisy HR
        var threeStages = makeLinearStages(speedsKmh: [9, 10, 11]) { 125 + ($0 - 9) * 10 }
        threeStages[1].meanHeartRateBPM += 15
        let threeResult = VO2MaxEstimator.screenOpticalHROutlier(threeStages)
        #expect(threeResult.droppedCount == 0)
        #expect(threeResult.kept.count == 3)

        // 5-stage run with +15 bpm optical cadence-lock spike on stage index 2
        var spikedFive = cleanFive
        spikedFive[2].meanHeartRateBPM += 15
        let spikedResult = VO2MaxEstimator.screenOpticalHROutlier(spikedFive)
        #expect(spikedResult.droppedCount == 1)
        #expect(spikedResult.kept.count == 4)
        #expect(!spikedResult.kept.contains(where: { $0.speedKmh == 11 }))

        // estimateFromStages defaults to screenOutliers: false; robust mode screens it
        let profile = UserPhysiologyProfile(customMaxHeartRateBPM: 205)
        let cleanEstimate = try #require(VO2MaxEstimator.estimateFromStages(cleanFive, profile: profile).value)
        let unscreenedEstimate = try #require(VO2MaxEstimator.estimateFromStages(spikedFive, profile: profile).value)
        let screenedEstimate = try #require(VO2MaxEstimator.estimateFromStages(spikedFive, profile: profile, screenOutliers: true).value)

        #expect(unscreenedEstimate.stageCount == 5)
        #expect(screenedEstimate.stageCount == 4)
        #expect(abs(screenedEstimate.vo2MaxMLKgMin - cleanEstimate.vo2MaxMLKgMin) < 1e-6)
        #expect(abs(unscreenedEstimate.vo2MaxMLKgMin - cleanEstimate.vo2MaxMLKgMin) > 1.0)

        // Session wrapper estimateRobust(session:profile:) screens a single +15 bpm glitch stage
        let spikedSession = makeSession(
            duration: 1500,
            speed: { t in (9.0 + Double(min(4, t / 300))) / 3.6 },
            grade: { _ in 0.0 },
            hr: { t in
                let idx = min(4, t / 300)
                let baseHR = 125.0 + Double(idx) * 10.0
                return idx == 2 ? baseHR + 15.0 : baseHR
            }
        )
        let robustEst = try #require(VO2MaxEstimator.estimateRobust(session: spikedSession, profile: profile).value)
        let plainEst = try #require(VO2MaxEstimator.estimate(session: spikedSession, profile: profile).value)
        #expect(plainEst.stageCount == 5)
        #expect(robustEst.stageCount == 4)
        #expect(abs(robustEst.vo2MaxMLKgMin - cleanEstimate.vo2MaxMLKgMin) < 0.2)
    }

    @Test func dublinBenchmarkWave4DConstantsMatchSummary() {
        let best = DublinBenchmarkReference.bestMechanisticFlatModel
        #expect(best.sampleCount == 141)
        #expect(abs(best.biasMLKgMin - (-1.18)) < 1e-9)
        #expect(abs(best.maeMLKgMin - 5.22) < 1e-9)
        #expect(abs(best.mapePercent - 7.89) < 1e-9)
        #expect(abs(best.loaLowerMLKgMin - (-14.60)) < 1e-9)
        #expect(abs(best.loaUpperMLKgMin - 12.24) < 1e-9)
        #expect(abs(best.within5Percent - 59.6) < 1e-9)
        #expect(abs(best.pearsonR - 0.616) < 1e-9)

        let noise = DublinBenchmarkReference.opticalHRNoisePoints
        #expect(noise.count == 8)
        let cleanSigma = noise.filter { !$0.includesOutlier }.map(\.noiseSigmaBPM)
        let outlierSigma = noise.filter { $0.includesOutlier }.map(\.noiseSigmaBPM)
        #expect(cleanSigma == [0, 2, 4, 6])
        #expect(outlierSigma == [0, 2, 4, 6])
        #expect(noise.allSatisfy { $0.stabilizedMAE <= $0.olsMAE })
        #expect(noise.allSatisfy { $0.stabilizedRejectedPercent == 0.0 })

        let warnings = DublinBenchmarkReference.domainShiftWarnings
        #expect(warnings.count == 3)
        #expect(warnings.allSatisfy { $0.recreational38Bias >= 9.29 && $0.recreational38Bias <= 12.32 })
        #expect(warnings.allSatisfy { $0.recreational38Prediction > 47.0 })
    }

    @Test func runComparisonEngineImperialMetricMissingAndHeadlines() throws {
        let sessionA = makeSession(
            duration: 1800,
            speed: { _ in 2.68224 }, // 6.0 mph
            grade: { _ in 0.5 },
            hr: { t in t < 900 ? 142 : 146 },
            watchDistanceFactor: 0.96,
            cadenceSPM: 168
        )
        let sessionB = makeSession(
            duration: 1680,
            speed: { _ in 2.95 }, // faster
            grade: { _ in 2.6 }, // 2.1% steeper
            hr: { t in t < 840 ? 145 : 149 },
            watchDistanceFactor: 0.98,
            cadenceSPM: 174
        )
        let analysisA = WorkoutAnalyzer.analyze(session: sessionA)
        let analysisB = WorkoutAnalyzer.analyze(session: sessionB)

        let imperial = RunComparisonEngine.compare(
            sessionA: sessionA,
            analysisA: analysisA,
            sessionB: sessionB,
            analysisB: analysisB,
            units: .imperial
        )
        #expect(imperial.rows.count == 13)
        #expect(imperial.headlines.count >= 1 && imperial.headlines.count <= 3)

        let distanceRowImp = try #require(imperial.rows.first { $0.id == "distance" })
        #expect(distanceRowImp.runAFormatted.contains("mi"))
        #expect(distanceRowImp.runBFormatted.contains("mi"))

        let stepRowImp = try #require(imperial.rows.first { $0.id == "step_length" })
        #expect(stepRowImp.runAFormatted.contains("ft"))
        let climbRowImp = try #require(imperial.rows.first { $0.id == "equiv_climb" })
        #expect(climbRowImp.runAFormatted.contains("ft"))

        #expect(imperial.headlines.contains { $0.contains("Run B was") && $0.contains("flat-equivalent time") && $0.contains("higher average grade") })
        #expect(imperial.headlines.contains { $0.contains("Aerobic efficiency changed by") && $0.contains("m/beat") })

        let metric = RunComparisonEngine.compare(
            sessionA: sessionA,
            analysisA: analysisA,
            sessionB: sessionB,
            analysisB: analysisB,
            units: .metric
        )
        let distanceRowMet = try #require(metric.rows.first { $0.id == "distance" })
        #expect(distanceRowMet.runAFormatted.contains("km"))
        let speedRowMet = try #require(metric.rows.first { $0.id == "speed_pace" })
        #expect(speedRowMet.runAFormatted.contains("km/h") && speedRowMet.runAFormatted.contains("/km"))
        let stepRowMet = try #require(metric.rows.first { $0.id == "step_length" })
        #expect(stepRowMet.runAFormatted.contains(" m"))
        let climbRowMet = try #require(metric.rows.first { $0.id == "equiv_climb" })
        #expect(climbRowMet.runAFormatted.contains(" m"))

        // Missing metrics emit "—" and never fabricate 0
        let missingHRSession = makeSession(
            duration: 900,
            speed: { _ in 2.8 },
            grade: { _ in nil },
            hr: { _ in nil },
            cadenceSPM: nil,
            includeHeartRate: false
        )
        let missingAnalysis = WorkoutAnalyzer.analyze(session: missingHRSession)
        let partial = RunComparisonEngine.compare(
            sessionA: sessionA,
            analysisA: analysisA,
            sessionB: missingHRSession,
            analysisB: missingAnalysis,
            units: .metric
        )
        for id in ["avg_incline", "flat_equiv_time", "equiv_climb", "avg_hr", "peak_hr", "efficiency", "cardiac_drift", "cadence"] {
            let row = try #require(partial.rows.first { $0.id == id })
            #expect(row.runBFormatted == "—", "Expected missing value for \(id)")
            #expect(row.deltaFormatted == "—", "Expected missing delta for \(id)")
        }
    }
}
