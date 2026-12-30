import Foundation
import Testing
@testable import RunLabCore

@Suite("Analytics")
struct AnalyticsEngineTests {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = UserPhysiologyProfile(customMaxHeartRateBPM: 200)

    func run(_ duration: Int = 1200, speed: (Int) -> Double = { _ in 3 },
             grade: (Int) -> Double? = { _ in 0 }, hr: (Int) -> Double? = { _ in 150 }) -> MatchedRunSession {
        let end = date.addingTimeInterval(Double(duration))
        var samples: [TreadmillSample] = []
        var readings: [HeartRateSample] = []
        var distance = 0.0
        for t in stride(from: 0, through: duration, by: 5) {
            let time = date.addingTimeInterval(Double(t))
            samples.append(.init(timestamp: time, elapsedMonotonicSeconds: Double(t), speedMetersPerSecond: speed(t),
                                 inclinePercent: grade(t), cumulativeDistanceMeters: distance))
            if t < duration { distance += speed(t) * 5 }
            if let bpm = hr(t) { readings.append(.init(timestamp: time, bpm: bpm)) }
        }
        let watch = HealthKitWorkoutRecord(startDate: date, endDate: end, watchTotalDistanceMeters: distance * 0.96,
                                            heartRateSamples: readings)
        let belt = TreadmillSessionRecord(startDate: date, endDate: end, captureMode: .ftmsLive,
                                          samples: samples, totalDistanceMeters: distance)
        return .init(healthKitWorkout: watch, treadmillSession: belt)
    }

    func manual() -> MatchedRunSession {
        var session = run(1800)
        session.treadmillSession?.samples = []
        session.treadmillSession?.captureMode = .manualConsole
        session.treadmillSession?.manualEntry = .init(totalDistanceMeters: 5400, averageInclinePercent: 2,
                                                       isConfirmedConstantWorkload: true)
        return session
    }

    func stages(_ rates: [Double]) -> [VO2MaxStagePoint] {
        let id = UUID()
        return rates.enumerated().map { i, hr in
            .init(sessionID: id, speedKmh: 9 + Double(i), inclinePercent: 0, meanHeartRateBPM: hr,
                  estimatedVO2MLKgMin: -1, durationSeconds: 180)
        }
    }

    @Test(arguments: [(4.8, 145.0, 44.7295), (6.5, 165.0, 48.6970)])
    func singleRunWatchDistance(mph: Double, bpm: Double, expected: Double) throws {
        var session = run(600, hr: { _ in bpm })
        session.treadmillSession = nil
        session.healthKitWorkout?.watchTotalDistanceMeters = mph * 0.44704 * 600
        let teen = UserPhysiologyProfile(ageYears: 17)
        let result = try #require(VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value)
        #expect(abs(result.vo2MaxMLKgMin - expected) < 0.001)
        #expect(result.isTeenExploratory)

        session.healthKitWorkout?.endDate = date.addingTimeInterval(720)
        session.healthKitWorkout?.heartRateSamples.removeAll { $0.timestamp < date.addingTimeInterval(60) }
        session.healthKitWorkout?.heartRateSamples.append(.init(timestamp: date, bpm: 90))
        let paused = try #require(VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value)
        #expect(abs(paused.vo2MaxMLKgMin - expected) < 0.001)
    }

    @Test func singleRunExcludesWalkingAndItsHeartRate() throws {
        func running(_ t: Int) -> Bool { (180..<780).contains(t) }
        var session = run(960, speed: { (running($0) ? 5.5 : 3) * 0.44704 },
                          hr: { running($0) ? 150 : ($0 < 180 ? 130 : 170) })
        let teen = UserPhysiologyProfile(ageYears: 17)
        let belt = try #require(VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value)
        #expect(abs(belt.vo2MaxMLKgMin - 48.1176) < 0.001)

        session.healthKitWorkout?.watchTotalDistanceMeters = session.treadmillSession?.totalDistanceMeters
        session.treadmillSession = nil
        session.healthKitWorkout?.watchRunningSpeedSamples = [(0, 180), (180, 780), (780, 960)].map { t, end in
            .init(start: date.addingTimeInterval(Double(t)),
                  end: date.addingTimeInterval(Double(end)),
                  value: (running(t) ? 5.5 : 3) * 0.44704)
        }
        let watch = try #require(VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value)
        #expect(abs(watch.vo2MaxMLKgMin - 48.1176) < 0.001)
        session.healthKitWorkout?.heartRateSamples = [.init(timestamp: date.addingTimeInterval(480), bpm: 150)]
        #expect(!VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).isAvailable)
    }

    @Test func singleRunRequiresPairedRunningCoverageAndSubmaximalHR() throws {
        let teen = UserPhysiologyProfile(ageYears: 17)
        func estimate(_ bpm: Double, seconds: Int) -> VO2MaxEstimate? {
            let session = run(360, speed: { $0 < 120 + seconds ? 2 : 1 },
                              hr: { $0 < 120 ? 90 : bpm })
            return VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value
        }
        #expect(estimate(145, seconds: 175) == nil)
        let value = try #require(estimate(145, seconds: 180))
        #expect(abs(value.vo2MaxMLKgMin - 41.9282) < 0.001)
        #expect(estimate(107, seconds: 180) == nil)
        #expect(estimate(191, seconds: 180) == nil)
    }

    @Test func acsm() throws {
        let cost = try #require(ACSMMetabolicModel.runningVO2(speedMetersPerSecond: 10 / 3.6, inclinePercent: 1))
        #expect(abs(cost - 38.333333333333) < 1e-8)
        #expect(ACSMMetabolicModel.evaluate(speedMetersPerSecond: 8.04 / 3.6, inclinePercent: 0).isAvailable)
        for grade in [nil, -1.0, Double.nan, .infinity] {
            #expect(!ACSMMetabolicModel.evaluate(speedMetersPerSecond: 3, inclinePercent: grade).isAvailable)
        }
        for speed in [0, 2, Double.nan, .infinity] {
            #expect(!ACSMMetabolicModel.evaluate(speedMetersPerSecond: speed, inclinePercent: 0).isAvailable)
        }
    }

    @Test func dublinParity() throws {
        struct Stage: Decodable {
            let speed_kmh: Double
            let mean_hr_bpm: Double
            let incline_percent: Double?
            let expected_stage_vo2_ml_kg_min: Double?
        }
        struct Vector: Decodable {
            let stages: [Stage]
            let age_years: Int?
            let expected_status: String
            let slope, intercept, r_squared, vo2_estimate, lt_speed_mps, lt_hr_bpm, deflection_confidence: Double?
        }
        struct Fixture: Decodable {
            let vo2_vectors, lactate_deflection_vectors: [Vector]
            let parity_tolerance: Double
        }
        let url = try #require(Bundle.module.url(forResource: "dublin_math_parity_vectors", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        func compare(_ actual: Double, _ expected: Double?) {
            guard let reference = expected else { Issue.record("Missing expected value"); return }
            #expect(abs(actual - reference) <= fixture.parity_tolerance)
        }
        for vector in fixture.vo2_vectors + fixture.lactate_deflection_vectors {
            var points = stages(vector.stages.map(\.mean_hr_bpm))
            for (i, stage) in vector.stages.enumerated() {
                points[i].speedKmh = stage.speed_kmh
                if let grade = stage.incline_percent { points[i].inclinePercent = grade }
                if let expected = stage.expected_stage_vo2_ml_kg_min, stage.speed_kmh > 8.04 {
                    let actual = try #require(ACSMMetabolicModel.runningVO2(speedMetersPerSecond: stage.speed_kmh / 3.6,
                                                                          inclinePercent: stage.incline_percent))
                    compare(actual, expected)
                }
            }
            if let age = vector.age_years {
                let result = VO2MaxEstimator.estimateFromStages(points, profile: .init(ageYears: age))
                #expect(result.isAvailable == (vector.expected_status == "available"))
                if let v = result.value {
                    compare(v.vo2MaxMLKgMin, vector.vo2_estimate)
                    compare(v.slopeVO2PerBPM, vector.slope)
                    compare(v.interceptVO2, vector.intercept)
                    compare(v.rSquared, vector.r_squared)
                    #expect(v.standardErrorMLKgMin >= 3.5)
                    #expect(result.quality == (age < 18 ? .exploratoryTeen : .good))
                }
            } else {
                let result = LactateThresholdEstimator.estimateFromStages(points)
                #expect(result.isAvailable == (vector.expected_status == "available"))
                if let v = result.value {
                    compare(v.thresholdSpeedMetersPerSecond, vector.lt_speed_mps)
                    compare(v.thresholdHeartRateBPM, vector.lt_hr_bpm)
                    compare(v.deflectionConfidence, vector.deflection_confidence)
                }
            }
        }
    }

    @Test func stageRefusals() {
        let good = stages([120, 130, 140])
        #expect(!VO2MaxEstimator.estimateFromStages(good, profile: .init()).isAvailable)
        #expect(!VO2MaxEstimator.estimateFromStages([good[0], good[2], good[1]], profile: profile).isAvailable)
        #expect(!VO2MaxEstimator.estimateFromStages(stages([120, 171, 130, 140]), profile: profile).isAvailable)
        #expect(!VO2MaxEstimator.estimateFromStages(stages([109, 130, 150]), profile: profile).isAvailable)
        #expect(VO2MaxEstimator.estimateFromStages(stages([130, 150, 170]), profile: profile, isDemo: true).quality == .syntheticDemo)
        var invalid = good
        invalid[0].speedKmh = 8.04
        #expect(!VO2MaxEstimator.estimateFromStages(invalid, profile: profile).isAvailable)
        invalid[0].speedKmh = 9
        invalid[0].inclinePercent = -1
        #expect(!VO2MaxEstimator.estimateFromStages(invalid, profile: profile).isAvailable)
        invalid[0].inclinePercent = 0
        invalid[2].speedKmh = 30
        #expect(!VO2MaxEstimator.estimateFromStages(invalid, profile: profile).isAvailable)
    }

    @Test func steadyTailAndPooling() throws {
        let session = run(450, speed: { 2.5 + Double($0 / 150) * 0.5 },
                          hr: { $0 % 150 < 60 ? 100 : 120 + Double($0 / 150) * 15 })
        let points = VO2MaxEstimator.extractSteadyStages(from: session)
        #expect(points.map(\.meanHeartRateBPM) == [120, 135, 150])
        #expect(VO2MaxEstimator.estimate(session: session, profile: profile).isAvailable)
        let extra = run(150, speed: { _ in 2.5 }, hr: { _ in 120 })
        let pooled = VO2MaxEstimator.estimateLongitudinal(sessions: [session, extra], profile: profile, referenceDate: date)
        let value = try #require(pooled.value)
        #expect(value.pooledSessionCount == 2)
        #expect(value.stageCount == 3)
        #expect(!VO2MaxEstimator.estimateLongitudinal(sessions: [session], profile: profile,
            referenceDate: date.addingTimeInterval(29 * 86400)).isAvailable)
        #expect(!VO2MaxEstimator.estimateLongitudinal(sessions: [extra, extra, extra], profile: profile, referenceDate: date).isAvailable)
        #expect(VO2MaxEstimator.extractSteadyStages(from: run(145)).isEmpty)
        #expect(VO2MaxEstimator.extractSteadyStages(from: run(150, grade: { _ in nil })).isEmpty)
        #expect(VO2MaxEstimator.extractSteadyStages(from: run(150, hr: { $0 < 115 ? 140 : nil })).count == 1)
        #expect(VO2MaxEstimator.extractSteadyStages(from: run(150, hr: { $0 < 110 ? 140 : nil })).isEmpty)
    }

    @Test func flatCostAndCoverage() throws {
        let ratio = FlatEquivalentPaceEngine.costRatio(inclinePercent: 10)
        #expect(abs(ratio - (0.001554 - 0.00304 - 0.0433 + 0.463 + 1.95 + 3.6) / 3.6) < 1e-9)
        #expect(FlatEquivalentPaceEngine.costRatio(inclinePercent: -90) == 0.7)
        #expect(FlatEquivalentPaceEngine.costRatio(inclinePercent: 90) == FlatEquivalentPaceEngine.costRatio(inclinePercent: 30))
        let session = run(100, grade: { $0 < 40 ? 0 : $0 < 80 ? 10 : nil })
        let result = try #require(FlatEquivalentPaceEngine.evaluate(session: session).value)
        #expect(result.actualDurationSeconds == 80)
        #expect(abs(result.timeDeltaSeconds - (40 / ratio - 40)) < 1e-8)
        #expect(abs(result.equivalentElevationGainMeters - 120 * sin(atan(0.1))) < 1e-8)
        #expect(!FlatEquivalentPaceEngine.evaluate(session: run(100, grade: { $0 < 75 ? 1 : nil })).isAvailable)
        #expect(!FlatEquivalentPaceEngine.evaluate(session: run(100, speed: { _ in 0.5 })).isAvailable)
        #expect(FlatEquivalentPaceEngine.evaluate(session: manual()).value?.actualDistanceMeters == 5400)
        var missing = manual()
        missing.treadmillSession?.manualEntry?.averageInclinePercent = nil
        #expect(!FlatEquivalentPaceEngine.evaluate(session: missing).isAvailable)
    }

    @Test func driftMediansWarmupAndGaps() throws {
        let session = run(1380, hr: { t in t < 180 ? 100 : t % 30 == 0 ? 200 : t < 780 ? 150 : 156 })
        let value = try #require(CardiacDriftAnalyzer.analyze(session: session).value)
        #expect(abs(value.driftPercent - 4) < 1e-8)
        #expect(value.steadyDurationSeconds == 1200)
        #expect(value.earlyHalfMeanHRBPM == 150)
        #expect(value.lateHalfMeanHRBPM == 156)
        #expect(!CardiacDriftAnalyzer.analyze(session: run(1195)).isAvailable)
        #expect(!CardiacDriftAnalyzer.analyze(session: run(1200, speed: { $0 < 600 ? 3 : 3.2 })).isAvailable)
        #expect(!CardiacDriftAnalyzer.analyze(session: run(1200, grade: { $0 < 600 ? 0 : 0.4 })).isAvailable)
        #expect(!CardiacDriftAnalyzer.analyze(session: run(1200, grade: { _ in nil })).isAvailable)
        #expect(CardiacDriftAnalyzer.analyze(session: manual()).isAvailable)
        var unconfirmed = manual()
        unconfirmed.treadmillSession?.manualEntry?.isConfirmedConstantWorkload = false
        #expect(!CardiacDriftAnalyzer.analyze(session: unconfirmed).isAvailable)
        for omitted in [[0, 1], [1, 4, 7], [20, 21], [0, 2]] {
            let gaps = run(1200, hr: { omitted.contains($0 / 30) ? nil : 150 })
            #expect(CardiacDriftAnalyzer.analyze(session: gaps).isAvailable == (omitted == [0, 2]))
        }
    }

    @Test func efficiencyCoverage() throws {
        let session = run(300, hr: { $0 < 210 ? 150 : nil })
        let result = EfficiencyAnalyzer.analyze(session: session)
        let value = try #require(result.value)
        #expect(value.meanSpeedMetersPerMinute == 180)
        #expect(value.metersPerBeat == 1.2)
        #expect(result.provenance == .derived)
        #expect(!EfficiencyAnalyzer.analyze(session: run(295)).isAvailable)
        #expect(!EfficiencyAnalyzer.analyze(session: run(300, hr: { $0 < 205 ? 150 : nil })).isAvailable)
        #expect(!EfficiencyAnalyzer.analyze(session: run(300, speed: { _ in 0 })).isAvailable)
    }

    @Test func singleSourceAndBoundaries() throws {
        var session = run(300)
        let watch = try #require(session.healthKitWorkout?.source)
        let phone = SampleSourceMetadata(sourceName: "Phone", bundleIdentifier: "phone")
        let end = session.endDate
        session.healthKitWorkout?.stepCountSamples = [
            .init(start: date, end: end, value: 900, source: phone), .init(start: date, end: end, value: 750, source: watch)]
        let value = try #require(BiomechanicsAnalyzer.analyze(session: session).value)
        #expect(value.cadenceStepsPerMinute == 150)
        #expect(value.averageStepLengthMeters == 1.2)
        #expect(value.totalSteps == 750)
        session.healthKitWorkout?.stepCountSamples[1].start = date.addingTimeInterval(-16)
        let partial = BiomechanicsAnalyzer.analyze(session: session)
        #expect(partial.quality == .partial)
        #expect(partial.value?.averageStepLengthMeters == nil)
        session.healthKitWorkout?.stepCountSamples[1].start = date.addingTimeInterval(-15)
        #expect(BiomechanicsAnalyzer.analyze(session: session).value?.averageStepLengthMeters == 1.2)
        session.treadmillSession = nil
        #expect(BiomechanicsAnalyzer.analyze(session: session).value?.averageStepLengthMeters == nil)
        session.healthKitWorkout?.stepCountSamples = []
        #expect(!BiomechanicsAnalyzer.analyze(session: session).isAvailable)
    }

    @Test func deviceAgreement() throws {
        var a = run(1000, speed: { _ in 2.5 })
        let b = run(1000)
        var c = run(1000, speed: { _ in 4 })
        c.healthKitWorkout?.watchTotalDistanceMeters = 4160
        a.healthKitWorkout?.watchTotalDistanceMeters = 2500
        let value = try #require(DeviceAgreementAnalyzer.summarize(sessions: [a, a, b, c]).value)
        #expect(value.points.count == 3)
        #expect(value.meanSignedPercent == 0)
        #expect(value.meanAbsolutePercent == 8.0 / 3)
        #expect(value.standardDeviationPercent == 4)
        #expect(value.lowerLimitOfAgreementPercent == -7.84)
        #expect(value.upperLimitOfAgreementPercent == 7.84)
        #expect(value.speedBands.map(\.sampleCount) == [1, 1, 1])
        #expect(!DeviceAgreementAnalyzer.summarize(sessions: [a, a]).isAvailable)
        #expect(DeviceAgreementAnalyzer.analyze(session: manual()).value?.treadmillProvenance == .manualInput)
        a.healthKitWorkout?.startDate = date.addingTimeInterval(-20)
        #expect(!DeviceAgreementAnalyzer.analyze(session: a).isAvailable)
        do {
            var partial = b
            let start = date.addingTimeInterval(100)
            let end = date.addingTimeInterval(600)
            partial.matchMetadata = .init(overlapSeconds: 500, overlapRatio: 0.5, matchedMovingIntervals: [.init(start: start, end: end)])
            #expect(!DeviceAgreementAnalyzer.analyze(session: partial).isAvailable)
            partial.healthKitWorkout?.watchDistanceSamples = [.init(start: start, end: end, value: 1440)]
            #expect(DeviceAgreementAnalyzer.analyze(session: partial).value?.signedDisagreementPercent == -4)
        }
    }

    @Test func intervalDwellAndRecovery() throws {
        func intervals(dip: Int, missing: Bool = false) -> MatchedRunSession {
            run(360, speed: { t in
                if (90..<(90 + dip)).contains(t) { return 2 }
                return (60..<135).contains(t) || (210..<270).contains(t) ? 3 : 2
            }, grade: { _ in nil }, hr: { t in
                if missing && t == 150 { return nil }
                return (135...195).contains(t) ? 170 - Double(t - 135) / 2 : 170
            })
        }
        let result = try #require(IntervalDetector.detect(session: intervals(dip: 10)).value)
        #expect(result.baselineSpeedMetersPerSecond == 2)
        #expect(result.intervals.count == 2)
        let first = result.intervals[0]
        #expect(first.durationSeconds == 75)
        #expect(first.distanceMeters == 215)
        #expect(first.meanInclinePercent == nil)
        #expect(first.heartRateRecovery30sBPM == 15)
        #expect(first.heartRateRecovery60sBPM == 30)
        #expect(IntervalDetector.detect(session: intervals(dip: 15)).value?.intervals.count == 3)
        #expect(IntervalDetector.detect(session: intervals(dip: 0, missing: true)).value?.intervals.first?.heartRateRecovery30sBPM == nil)
        #expect(!IntervalDetector.detect(session: run()).isAvailable)
        #expect(!IntervalDetector.detect(session: run(180, speed: { (30..<55).contains($0) || (90..<120).contains($0) ? 3 : 2 })).isAvailable)
    }

    @Test func deflectionRefusals() {
        for rates in [[120.0, 130, 140, 145], [120, 125, 130, 135, 137], [120, 130, 140, 150, 160], [120, 125, 130, 145, 160]] {
            #expect(!LactateThresholdEstimator.estimateFromStages(stages(rates)).isAvailable)
        }
        var points = stages([120, 130, 140, 145, 150])
        points[1].speedKmh = 9
        #expect(!LactateThresholdEstimator.estimateFromStages(points).isAvailable)
        for i in points.indices { points[i].speedKmh = 9 + Double(i) / 2 }
        #expect(!LactateThresholdEstimator.estimateFromStages(points).isAvailable)
    }

    @Test func racePrediction() throws {
        let runA = run(720, hr: { _ in 188 })
        let runB = run(720, speed: { _ in 2.8 }, hr: { _ in 188 })
        let result = try #require(RaceTimePredictor.predict(sessions: [runB, runA], profile: profile, referenceDate: date).value)
        #expect(result.anchorSessionID == runA.id)
        #expect(result.usesFlatEquivalentAnchor)
        #expect(result.predictions.count == 4)
        for item in result.predictions {
            let expected = 720 * pow(item.distance.meters / 2160, item.distance == .halfMarathon ? 1.08 : 1.06)
            #expect(abs(item.predictedSeconds - expected) < 1e-8)
            #expect(item.optimisticSeconds < expected && item.conservativeSeconds > expected)
        }
        let low = run(720, grade: { _ in nil }, hr: { _ in 130 })
        let anchor = try #require(RaceTimePredictor.predict(sessions: [low], profile: profile, referenceDate: date).value)
        #expect(!anchor.usesFlatEquivalentAnchor)
        #expect(abs(anchor.predictions[0].predictedSeconds * 1.1 - result.predictions[0].predictedSeconds) < 1e-8)
        for bad in [manual(), run(715), run(720, speed: { _ in 2.7 }), run(720, hr: { _ in 129 }), run(720, hr: { _ in nil })] {
            #expect(!RaceTimePredictor.predict(sessions: [bad], profile: profile, referenceDate: date).isAvailable)
        }
        #expect(!RaceTimePredictor.predict(sessions: [runA], profile: .init(), referenceDate: date).isAvailable)
        #expect(!RaceTimePredictor.predict(sessions: [runA], profile: profile, referenceDate: date.addingTimeInterval(57 * 86400)).isAvailable)
    }

    @Test func recordsAndStats() throws {
        let recorded = run(3000, speed: { $0 < 500 ? 2 : 4 }, grade: { _ in 2 })
        let records = RecordsAndStatsEngine.personalRecords(sessions: [recorded])
        #expect(records.count == PersonalRecordCategory.allCases.count)
        #expect(records.first { $0.category == .fastestMile }?.value == 1609.344 / 4)
        #expect(records.first { $0.category == .fastest5K }?.value == 1250)
        #expect(records.first { $0.category == .fastest10K }?.value == 2500)
        #expect(records.first { $0.category == .highestSpeed10Min }?.value == 4)
        let flat = try #require(records.first { $0.category == .fastestFlatEquivalent5K })
        #expect(abs(flat.value - 1250 / FlatEquivalentPaceEngine.costRatio(inclinePercent: 2)) < 1e-7)
        #expect(RecordsAndStatsEngine.personalRecords(sessions: [manual()]).map(\.category) == [.longestDistance, .greatestElevationGain])
        let calendar = Calendar(identifier: .iso8601)
        for days in [1, 8, 31] {
            let stats = RecordsAndStatsEngine.summarize(sessions: [recorded, recorded, manual()],
                referenceDate: date.addingTimeInterval(Double(days) * 86400), calendar: calendar)
            #expect(stats.totalRuns == 2)
            #expect(stats.totalDistanceMeters == 16400)
            #expect(stats.totalActiveDurationSeconds == 4800)
            #expect(stats.last7DaysDistanceMeters == (days < 7 ? 16400 : 0))
            #expect(stats.last30DaysDistanceMeters == (days < 30 ? 16400 : 0))
            #expect(calendar.component(.weekday, from: stats.weeklyBuckets[0].weekStart) == 2)
        }
    }

    @Test func interruptionBoundaries() throws {
        for gap in 0...3 {
            var session = run(1000)
            let interval = TimeIntervalWindow(start: date.addingTimeInterval(495), end: date.addingTimeInterval(505))
            switch gap {
            case 0: session.treadmillSession?.interruptionIntervals = [interval]
            case 1: session.healthKitWorkout?.pauseIntervals = [interval]
            case 2: session.treadmillSession?.samples.remove(at: 100)
            default: session.treadmillSession?.samples[100].qualityFlag = .gap
            }
            let snapshot = WorkoutAnalyzer.analyze(session: session, profile: profile)
            #expect(snapshot.synchronizedTrace[500].isGap)
            #expect(snapshot.synchronizedTrace[500].estimatedVO2MLKgMin == nil)
            #expect(snapshot.synchronizedTrace[0].estimatedVO2MLKgMin == 39.5)
            #expect(snapshot.synchronizedTrace[0].heartRateBPM == 150)
            #expect(snapshot.flatEquivalent.value?.actualDurationSeconds == (gap == 3 ? 995 : 990))
            #expect(!RaceTimePredictor.predict(sessions: [session], profile: profile, referenceDate: date).isAvailable)
            #expect(RecordsAndStatsEngine.personalRecords(sessions: [session]).map(\.category) == [.longestDistance])
        }
    }

    @Test func emptyAndWatchOnly() {
        let empty = WorkoutAnalyzer.analyze(session: .init())
        #expect(empty.synchronizedTrace.isEmpty)
        #expect(empty.averageSpeedMetersPerSecond == nil)
        #expect(empty.averageHeartRateBPM == nil)
        #expect(empty.heartRateCoverageRatio == 0)
        #expect(!empty.deviceAgreement.isAvailable)
        var watch = run(300)
        watch.treadmillSession = nil
        let snapshot = WorkoutAnalyzer.analyze(session: watch)
        #expect(snapshot.heartRateCoverageRatio == 1)
        #expect(snapshot.efficiency.isAvailable)
        #expect(snapshot.synchronizedTrace.allSatisfy { $0.speedMetersPerSecond == nil && $0.estimatedVO2MLKgMin == nil })
        #expect(!snapshot.flatEquivalent.isAvailable)
    }

    @Test func clockAlignmentAndGapClipping() throws {
        var session = run(300)
        session.matchMetadata = .init(overlapSeconds: 290, overlapRatio: 290 / 300, clockOffsetSeconds: 10)
        let trace = WorkoutAnalyzer.synchronizedTrace(session: session)
        #expect(trace[9].isGap)
        #expect(trace[10].speedMetersPerSecond == 3)
        #expect(trace[10].heartRateBPM == 150)
        #expect(!DeviceAgreementAnalyzer.analyze(session: session).isAvailable)
        let flat = try #require(FlatEquivalentPaceEngine.evaluate(session: session).value)
        #expect(flat.actualDistanceMeters == 870)
        #expect(!RecordsAndStatsEngine.evaluate(sessions: [], referenceDate: date).isAvailable)
    }

    @Test func demoIntegration() throws {
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: date)
        let results = cohort.sessions.map { WorkoutAnalyzer.analyze(session: $0, profile: cohort.demoProfile) }
        #expect(results.contains { $0.vo2Max.quality == .syntheticDemo })
        #expect(results.contains { $0.lactateThreshold.quality == .syntheticDemo })
        #expect(results.contains { $0.cardiacDrift.quality == .syntheticDemo })
        #expect(results.contains { $0.intervals.value?.intervals.count == 5 && $0.intervals.value?.meanHRR60sBPM != nil })
        #expect(results.contains { $0.biomechanics.value?.averageStepLengthMeters != nil })
        let races = RaceTimePredictor.predict(sessions: cohort.sessions, profile: cohort.demoProfile, referenceDate: date)
        #expect(races.quality == .syntheticDemo)
        let stats = RecordsAndStatsEngine.evaluate(sessions: cohort.sessions, referenceDate: date)
        #expect(stats.quality == .syntheticDemo)
        let encoded = try JSONEncoder().encode(results)
        #expect(try JSONDecoder().decode([WorkoutAnalysisSnapshot].self, from: encoded) == results)
    }
}
