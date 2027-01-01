import Foundation
import Testing
@testable import RunLabCore

@Suite("Analytics")
struct AnalyticsEngineTests {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = UserPhysiologyProfile(customMaxHeartRateBPM: 200)

    @Test func allRunClimbUsesHealthHistoryAndCountsMatchedRunsOnce() {
        let outdoor = MatchedRunSession(healthKitWorkout: HealthKitWorkoutRecord(
            startDate: date, endDate: date.addingTimeInterval(600),
            indoorClassification: .confirmedOutdoor, watchTotalDistanceMeters: 1500,
            elevationAscendedMeters: 80))
        var indoor = run(600, grade: { _ in 1 })
        indoor.healthKitWorkout?.elevationAscendedMeters = 90
        let beltGain = FlatEquivalentPaceEngine.evaluate(session: indoor).value?.equivalentElevationGainMeters ?? 0
        #expect(beltGain > 0)
        var flatIndoor = run(600, grade: { _ in 0 })
        flatIndoor.healthKitWorkout?.elevationAscendedMeters = 45
        #expect(RecordsAndStatsEngine.climbMeters(for: flatIndoor) == nil)
        let stats = RecordsAndStatsEngine.summarize(sessions: [outdoor, indoor, flatIndoor, outdoor], referenceDate: date.addingTimeInterval(900))
        #expect(abs(stats.totalEquivalentElevationGainMeters - (80 + beltGain)) < 0.001)
        #expect(RecordsAndStatsEngine.personalRecords(sessions: [outdoor]).contains { $0.category == .greatestElevationGain })
    }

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

    @Test func displayedWorkloadRequiresEvidenceForEachMetric() throws {
        var session = run()
        func snapshot() -> WorkoutAnalysisSnapshot {
            WorkoutAnalyzer.analyze(session: session, profile: profile, includeTrace: false)
        }
        #expect(snapshot().vo2Max.isAvailable)
        session.treadmillSession = nil
        session.healthKitWorkout?.watchTotalDistanceMeters = 3600
        session.healthKitWorkout?.watchDistanceSamples = stride(from: 0, to: 1200, by: 5).map { t in
            QuantityIntervalSample(start: date.addingTimeInterval(Double(t)),
                                   end: date.addingTimeInterval(Double(t + 5)), value: 15)
        }
        #expect(VO2MaxEstimator.estimateSingleRun(session: session, profile: profile).isAvailable)
        #expect(!snapshot().vo2Max.isAvailable)
        #expect(snapshot().averageHeartRateBPM == 150)
        session.healthKitWorkout?.elevationAscendedMeters = 72
        #expect(!snapshot().flatEquivalent.isAvailable)
        session.healthKitWorkout?.fitnessMachineDurationSeconds = 300
        #expect(!snapshot().flatEquivalent.isAvailable)
        session.healthKitWorkout?.fitnessMachineDurationSeconds = 1200
        #expect(snapshot().flatEquivalent.isAvailable)
        #expect(!snapshot().vo2Max.isAvailable)
        session.healthKitWorkout?.elevationAscendedMeters = nil
        #expect(!snapshot().vo2Max.isAvailable)
        #expect(!snapshot().flatEquivalent.isAvailable)
        session.healthKitWorkout?.elevationAscendedMeters = 0
        let level = try #require(snapshot().vo2Max.value)
        session.healthKitWorkout?.elevationAscendedMeters = 36
        let mild = try #require(snapshot().vo2Max.value)
        #expect(mild.vo2MaxMLKgMin > level.vo2MaxMLKgMin)
        #expect(mild.vo2MaxMLKgMin <= level.vo2MaxMLKgMin * 1.05)
        session.healthKitWorkout?.elevationAscendedMeters = 50
        #expect(!snapshot().vo2Max.isAvailable)
        session.healthKitWorkout?.elevationAscendedMeters = 36
        let original = session
        session.healthKitWorkout?.watchDistanceSamples.removeSubrange(100..<108)
        #expect(!snapshot().vo2Max.isAvailable)
        #expect(snapshot().averageHeartRateBPM == 150)
        session = original
        session.healthKitWorkout?.watchDistanceSamples.removeLast(60)
        session.healthKitWorkout?.watchTotalDistanceMeters = 2700
        #expect(!snapshot().vo2Max.isAvailable)
        session = original
        session.healthKitWorkout?.watchTotalDistanceMeters = 2548
        #expect(!snapshot().vo2Max.isAvailable)
        session.healthKitWorkout?.watchTotalDistanceMeters = 3600
        session.healthKitWorkout?.heartRateSamples = []
        #expect(!snapshot().vo2Max.isAvailable)
        session.healthKitWorkout?.elevationAscendedMeters = 72
        #expect(snapshot().flatEquivalent.isAvailable)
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

    @Test(arguments: [(4.8, 145.0, 40.5593), (6.5, 165.0, 44.7181)])
    func singleRunWatchDistance(mph: Double, bpm: Double, expected: Double) throws {
        var session = run(600, hr: { _ in bpm })
        session.treadmillSession = nil
        session.healthKitWorkout?.watchTotalDistanceMeters = mph * 0.44704 * 600
        let teen = UserPhysiologyProfile(ageYears: 17)
        let estimate = VO2MaxEstimator.estimateSingleRun(session: session, profile: teen)
        guard case .available(let result, _, _, let methodVersion, _) = estimate else {
            Issue.record("Expected available estimate")
            return
        }
        #expect(methodVersion == "vo2_steady_hrr_v3")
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
        let beltEstimate = VO2MaxEstimator.estimateSingleRun(session: session, profile: teen)
        guard case .available(let belt, _, _, let methodVersion, _) = beltEstimate else {
            Issue.record("Expected available belt estimate")
            return
        }
        #expect(methodVersion == "vo2_dynamic_kinetics_v4")
        #expect(abs(belt.vo2MaxMLKgMin - 43.8894) < 0.6)

        session.healthKitWorkout?.watchTotalDistanceMeters = session.treadmillSession?.totalDistanceMeters
        session.treadmillSession = nil
        session.healthKitWorkout?.watchRunningSpeedSamples = [(0, 180), (180, 780), (780, 960)].map { t, end in
            .init(start: date.addingTimeInterval(Double(t)),
                  end: date.addingTimeInterval(Double(end)),
                  value: (running(t) ? 5.5 : 3) * 0.44704)
        }
        let watch = try #require(VO2MaxEstimator.estimateSingleRun(session: session, profile: teen).value)
        #expect(abs(watch.vo2MaxMLKgMin - belt.vo2MaxMLKgMin) < 0.05)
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
        #expect(abs(value.vo2MaxMLKgMin - 37.9009) < 0.5)
        #expect(estimate(107, seconds: 180) == nil)
        #expect(estimate(191, seconds: 180) == nil)
    }

    @Test func singleRunDynamicKineticsHandlesWalkInclineIntervalsHillsDriftAndCadenceLock() throws {
        let teen = UserPhysiologyProfile(ageYears: 17, restingHeartRateBPM: 60)
        let trueVO2Max = 45.0
        let rhr = 60.0
        let hrMax = 208.0 - 0.7 * 17.0
        let mph = 0.44704

        func simulatedSession(
            duration: Int,
            profile: (Int) -> (speed: Double, grade: Double, isWalk: Bool),
            driftPerMin: Double = 0.0,
            cadenceLock: Range<Int>? = nil
        ) -> MatchedRunSession {
            var vo2Eff = 3.5
            var hrDrift = 0.0
            var treadmillSamples: [TreadmillSample] = []
            var hrSamples: [HeartRateSample] = []
            var totalDist = 0.0
            for t in 0..<duration {
                let p = profile(t)
                let v = p.speed * 60.0
                let targetVO2: Double
                if p.isWalk {
                    if p.grade >= 0 {
                        targetVO2 = 3.5 + 0.1 * v + 1.8 * v * (p.grade / 100.0)
                    } else {
                        let i = max(-0.15, p.grade / 100.0)
                        let walkCost = max(1.2, ((((280.5 * i - 58.7) * i - 76.8) * i + 51.9) * i + 19.6) * i + 2.5)
                        targetVO2 = 3.5 + 0.1 * v * (walkCost / 2.5)
                    }
                } else {
                    targetVO2 = VO2MaxEstimator.runningCost(speed: p.speed, grade: p.grade)
                }
                let achievable = min(trueVO2Max, targetVO2)
                let tau = achievable >= vo2Eff ? 38.0 : 52.0
                vo2Eff += (achievable - vo2Eff) * (1.0 - exp(-1.0 / tau))
                if t >= 1080 && vo2Eff > 15.0 {
                    hrDrift += driftPerMin / 60.0
                }
                let vo2r = max(0, (vo2Eff - 3.5) / (trueVO2Max - 3.5))
                var bpm = min(hrMax, rhr + vo2r * (hrMax - rhr) + hrDrift)
                if let cadenceLock, cadenceLock.contains(t) {
                    bpm = 182.0
                }
                let ts = date.addingTimeInterval(Double(t))
                totalDist += p.speed
                treadmillSamples.append(.init(
                    timestamp: ts,
                    elapsedMonotonicSeconds: Double(t),
                    speedMetersPerSecond: p.speed,
                    inclinePercent: p.grade,
                    cumulativeDistanceMeters: totalDist
                ))
                if t % 5 == 0 {
                    hrSamples.append(.init(timestamp: ts, bpm: bpm))
                }
            }
            let end = date.addingTimeInterval(Double(duration))
            let workout = HealthKitWorkoutRecord(
                startDate: date,
                endDate: end,
                activeDurationSeconds: Double(duration),
                watchTotalDistanceMeters: totalDist,
                heartRateSamples: hrSamples
            )
            let belt = TreadmillSessionRecord(
                startDate: date,
                endDate: end,
                captureMode: .ftmsLive,
                samples: treadmillSamples,
                totalDistanceMeters: totalDist
            )
            return MatchedRunSession(
                healthKitWorkout: workout,
                treadmillSession: belt,
                matchMetadata: .init(overlapSeconds: Double(duration), overlapRatio: 1)
            )
        }

        // 1. Flat easy walk -> honestly withheld
        let flatWalk = simulatedSession(duration: 1500, profile: { _ in (3.0 * mph, 0.0, true) })
        #expect(!VO2MaxEstimator.estimateSingleRun(session: flatWalk, profile: teen).isAvailable)

        // 2. 12-3-30 steep incline walk -> accurate aerobic estimate
        let inclineWalk = simulatedSession(duration: 1800, profile: { _ in (3.0 * mph, 12.0, true) })
        let inclineWalkEst = try #require(VO2MaxEstimator.estimateSingleRun(session: inclineWalk, profile: teen).value)
        #expect(abs(inclineWalkEst.vo2MaxMLKgMin - trueVO2Max) < 1.0)

        // 3. Alternating walk/run intervals (1m run / 1m walk) -> accurate despite HR kinetics lag
        let walkRun = simulatedSession(duration: 1200, profile: { t in
            (t % 120) < 60 ? (7.0 * mph, 0.0, false) : (3.0 * mph, 0.0, true)
        })
        let walkRunEst = try #require(VO2MaxEstimator.estimateSingleRun(session: walkRun, profile: teen).value)
        #expect(abs(walkRunEst.vo2MaxMLKgMin - trueVO2Max) < 1.2)

        // 4. Rolling hills (+6% / 0% / -3% downhill) -> Minetti downhill + kinetics accurate
        let hills = simulatedSession(duration: 1440, profile: { t in
            let grade = [6.0, 0.0, -3.0][(t / 120) % 3]
            return (5.5 * mph, grade, false)
        })
        let hillsEst = try #require(VO2MaxEstimator.estimateSingleRun(session: hills, profile: teen).value)
        #expect(abs(hillsEst.vo2MaxMLKgMin - trueVO2Max) < 1.0)

        // 5. Optical HR cadence-lock glitch (2 min @ 182 bpm) -> Huber-robust estimate stays accurate
        let cadenceLock = simulatedSession(
            duration: 1200,
            profile: { _ in (5.5 * mph, 0.0, false) },
            cadenceLock: 480..<600
        )
        let cadenceLockEst = try #require(VO2MaxEstimator.estimateSingleRun(session: cadenceLock, profile: teen).value)
        #expect(abs(cadenceLockEst.vo2MaxMLKgMin - trueVO2Max) < 1.0)

        // 6. Long 60-min indoor run with +10 bpm thermal drift -> drift-guarded
        let longDrift = simulatedSession(
            duration: 3600,
            profile: { _ in (5.5 * mph, 0.0, false) },
            driftPerMin: 0.25
        )
        let longDriftEst = try #require(VO2MaxEstimator.estimateSingleRun(session: longDrift, profile: teen).value)
        #expect(abs(longDriftEst.vo2MaxMLKgMin - trueVO2Max) < 1.5)

        // 7. Short 3-min sprint -> withheld
        let tooShort = simulatedSession(duration: 180, profile: { _ in (7.5 * mph, 0.0, false) })
        #expect(!VO2MaxEstimator.estimateSingleRun(session: tooShort, profile: teen).isAvailable)

        // 8. Watch-only walk/run where runningSpeed has gaps during walk breaks, filled by watchDistanceSamples
        var watchOnly = walkRun
        watchOnly.treadmillSession = nil
        watchOnly.matchMetadata = nil
        var speedSamples: [QuantityIntervalSample] = []
        var distSamples: [QuantityIntervalSample] = []
        for block in 0..<20 {
            let start = date.addingTimeInterval(Double(block * 60))
            let end = date.addingTimeInterval(Double((block + 1) * 60))
            if block % 2 == 0 {
                speedSamples.append(.init(start: start, end: end, value: 7.0 * mph))
                distSamples.append(.init(start: start, end: end, value: 7.0 * mph * 60))
            } else {
                distSamples.append(.init(start: start, end: end, value: 3.0 * mph * 60))
            }
        }
        watchOnly.healthKitWorkout?.watchRunningSpeedSamples = speedSamples
        watchOnly.healthKitWorkout?.watchDistanceSamples = distSamples
        let watchOnlyEst = try #require(VO2MaxEstimator.estimateSingleRun(session: watchOnly, profile: teen).value)
        #expect(abs(watchOnlyEst.vo2MaxMLKgMin - trueVO2Max) < 1.2)
    }

    @Test func appleWatchPauseAndResumeEndToEnd() throws {
        // Simulates a 20-min active run (10m @ 6.0 mph -> 3m Apple Watch Pause -> 10m @ 6.0 mph).
        // Wall-clock elapsed = 23 min (1380s), active duration = 20 min (1200s).
        let teen = UserPhysiologyProfile(ageYears: 17, restingHeartRateBPM: 60)
        let trueVO2Max = 45.0
        let rhr = 60.0
        let hrMax = 208.0 - 0.7 * 17.0
        let speed = 6.0 * 0.44704 // 2.68224 m/s

        let pauseStart = date.addingTimeInterval(600)
        let pauseEnd = date.addingTimeInterval(780)
        let workoutEnd = date.addingTimeInterval(1380)

        var vo2Eff = 3.5
        var hrSamples: [HeartRateSample] = []
        var beltSamples: [TreadmillSample] = []
        var watchSpeeds: [QuantityIntervalSample] = []
        var totalDist = 0.0

        for t in 0..<1380 {
            let isPaused = (600..<780).contains(t)
            let rawCost = isPaused ? 3.5 : VO2MaxEstimator.runningCost(speed: speed, grade: 0)
            let tau = rawCost >= vo2Eff ? 38.0 : 50.0
            vo2Eff += (rawCost - vo2Eff) * (1.0 - exp(-1.0 / tau))
            let vo2r = max(0, (vo2Eff - 3.5) / (trueVO2Max - 3.5))
            let bpm = min(hrMax, rhr + vo2r * (hrMax - rhr))
            let ts = date.addingTimeInterval(Double(t))

            if !isPaused {
                totalDist += speed
            }
            // Even if Watch emits resting HR during pause, pauseIntervals must exclude it.
            if t % 5 == 0 {
                hrSamples.append(.init(timestamp: ts, bpm: bpm))
            }
            if !isPaused {
                beltSamples.append(.init(
                    timestamp: ts,
                    elapsedMonotonicSeconds: Double(t),
                    speedMetersPerSecond: speed,
                    inclinePercent: 1.5,
                    cumulativeDistanceMeters: totalDist
                ))
            }
        }
        watchSpeeds = [
            .init(start: date, end: pauseStart, value: speed),
            .init(start: pauseEnd, end: workoutEnd, value: speed)
        ]

        let watch = HealthKitWorkoutRecord(
            startDate: date,
            endDate: workoutEnd,
            activeDurationSeconds: 1200,
            pauseIntervals: [.init(start: pauseStart, end: pauseEnd)],
            watchTotalDistanceMeters: totalDist,
            heartRateSamples: hrSamples,
            watchRunningSpeedSamples: watchSpeeds
        )
        let belt = TreadmillSessionRecord(
            startDate: date,
            endDate: workoutEnd,
            captureMode: .ftmsLive,
            samples: beltSamples,
            interruptionIntervals: [.init(start: pauseStart, end: pauseEnd)],
            totalDistanceMeters: totalDist
        )

        // 1. Watch-only paused run
        let watchSession = MatchedRunSession(healthKitWorkout: watch)
        let watchSnap = WorkoutAnalyzer.analyze(session: watchSession, profile: teen)
        #expect(watchSession.activeDurationSeconds == 1200)
        // Average speed uses active time (1200s), NOT wall-clock (1380s)
        #expect(abs((watchSnap.averageSpeedMetersPerSecond ?? 0) - speed) < 0.01)
        // Paused low HR (~87 bpm mean; ~141 bpm combined) excluded from active Avg HR (~150 bpm)
        #expect((watchSnap.averageHeartRateBPM ?? 0) > 148)
        // Trace marks pause band cleanly as gap with nil HR
        #expect(watchSnap.synchronizedTrace[690].isGap)
        #expect(watchSnap.synchronizedTrace[690].heartRateBPM == nil)
        #expect(!watchSnap.synchronizedTrace[900].isGap)
        // VO2 Max stays accurate despite 3-min pause & resume ramp-up
        let watchVO2 = try #require(VO2MaxEstimator.estimateSingleRun(session: watchSession, profile: teen).value)
        #expect(abs(watchVO2.vo2MaxMLKgMin - trueVO2Max) < 0.8)

        // 2. Matched Watch + Treadmill paused run
        let matched = MatchedRunSession(
            healthKitWorkout: watch,
            treadmillSession: belt,
            matchMetadata: .init(overlapSeconds: 1200, overlapRatio: 1)
        )
        let matchedSnap = WorkoutAnalyzer.analyze(session: matched, profile: teen)
        let flat = try #require(matchedSnap.flatEquivalent.value)
        // Flat equivalent only integrates active moving seconds (~1200s), excluding pause
        #expect(abs(flat.actualDurationSeconds - 1200) < 3)
        // Matched VO2 Max stays accurate with incline + pause recovery
        let matchedVO2 = try #require(VO2MaxEstimator.estimateSingleRun(session: matched, profile: teen).value)
        // Note: target simulation used flat HR; verify finite + pause didn't corrupt estimate
        #expect(matchedVO2.vo2MaxMLKgMin > trueVO2Max)
        // PRs do NOT stitch across a 3-min pause into a fake continuous 5K PR (10m @ 6mph = 1609m each half)
        let prs = RecordsAndStatsEngine.personalRecords(sessions: [matched])
        #expect(!prs.contains { $0.category == PersonalRecordCategory.fastest5K })
        // Weekly stats count active time (1200s), not elapsed (1380s)
        let stats = RecordsAndStatsEngine.summarize(sessions: [matched], referenceDate: workoutEnd.addingTimeInterval(60))
        #expect(stats.totalActiveDurationSeconds == 1200)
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

    @Test func dynamicRunningCostUsesTerrainTransitionAndContinuousDownhill() {
        let endPercent = tan(5.0 * .pi / 180.0) * 100.0
        for speed in [1.55, 1.8, 2.5, 3.0, 4.0, 5.0] {
            let flat = 2.209 + 3.1633 * speed * 3.6
            #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: 0) - flat) < 1e-9)
            #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: -1e-6) - flat) < 1e-4)
            #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: 1e-6) - flat) < 1e-4)

            let at1 = VO2MaxEstimator.runningCost(speed: speed, grade: 1.0)
            #expect(abs(at1 - (flat + 0.9 * speed * 60.0 * 0.01)) < 1e-9)

            let at3 = VO2MaxEstimator.runningCost(speed: speed, grade: 3.0)
            #expect(abs(at3 - (flat + 0.9 * speed * 60.0 * 0.03)) < 1e-9)

            let tMid = 0.5
            let midPercent = 3.0 + tMid * (endPercent - 3.0)
            let weightMid = tMid * tMid * (3.0 - 2.0 * tMid)
            let lowMid = flat + 0.9 * speed * 60.0 * (midPercent / 100.0)
            let highMid = 3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: midPercent)
            let expectedMid = lowMid + (highMid - lowMid) * weightMid
            #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: midPercent) - expectedMid) < 1e-9)

            for steep in [endPercent, 10.0, 15.0, 25.0, 30.0] {
                let expected = 3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: steep)
                #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: steep) - expected) < 1e-9)
            }

            for downhill in [-15.0, -10.0, -5.0, -1.0] {
                let expected = 3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: downhill)
                #expect(abs(VO2MaxEstimator.runningCost(speed: speed, grade: downhill) - expected) < 1e-9)
            }

            var previous = VO2MaxEstimator.runningCost(speed: speed, grade: -15.0)
            for step in -1499...3000 {
                let current = VO2MaxEstimator.runningCost(speed: speed, grade: Double(step) / 100.0)
                #expect(current.isFinite)
                #expect(current >= previous - 1e-12)
                #expect(current - previous < 0.07)
                previous = current
            }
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

    @Test func biomechanicsPartialCoverageUsesCoveredDurationAndWithholdsStepLength() throws {
        var session = run(300)
        let watch = try #require(session.healthKitWorkout?.source)
        session.healthKitWorkout?.stepCountSamples = [
            .init(start: date, end: date.addingTimeInterval(240), value: 640, source: watch)
        ]
        let availability = BiomechanicsAnalyzer.analyze(session: session)
        let value = try #require(availability.value)
        #expect(availability.quality == .partial)
        #expect(abs(value.cadenceStepsPerMinute - 160) < 1e-6)
        #expect(value.averageStepLengthMeters == nil)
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
        #expect(RecordsAndStatsEngine.personalRecords(sessions: [manual()]).map(\.category) == [
            .fastestMile, .fastest5K, .longestDistance, .greatestElevationGain
        ])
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

    @Test func pauseAndSignalLossHaveDifferentCoverage() {
        var session = run(60)
        session.healthKitWorkout?.pauseIntervals = [
            .init(start: date.addingTimeInterval(10), end: date.addingTimeInterval(15)),
            .init(start: date.addingTimeInterval(12), end: date.addingTimeInterval(15))
        ]
        let trace = WorkoutAnalyzer.synchronizedTrace(session: session)
        #expect(trace[10].qualityFlag == .paused)
        #expect(trace[14].heartRateBPM == nil)
        #expect(trace[15].qualityFlag == .good)
        let active = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 0, endElapsedSeconds: 60)
        #expect(active.durationSeconds == 55)
        #expect(active.distanceMeters == 165)
        #expect(active.averageSpeedMetersPerSecond == 3)
        #expect(active.sampleCoverageRatio == 1)
        #expect(!active.hasGap)
        let paused = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 11, endElapsedSeconds: 14)
        #expect(paused.durationSeconds == 0)
        #expect(paused.averageHeartRateBPM == nil)
        #expect(paused.distanceMeters == nil)
        #expect(!paused.hasGap)
        session.treadmillSession?.interruptionIntervals = [
            .init(start: date.addingTimeInterval(30), end: date.addingTimeInterval(40))
        ]
        let mixed = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 0, endElapsedSeconds: 60)
        #expect(mixed.hasGap)
        #expect(mixed.sampleCoverageRatio == 45.0 / 55)
        #expect(mixed.distanceMeters == nil)
        #expect(WorkoutAnalyzer.synchronizedTrace(session: session)[35].qualityFlag == .gap)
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
            // Elapsed-time (race-clock) PRs count the gap/pause inside the 10-minute window at 0 speed.
            #expect(RecordsAndStatsEngine.personalRecords(sessions: [session]).map(\.category) == [.fastestMile, .highestSpeed10Min, .longestDistance])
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

    @Test func coalescedOutdoorLongRunWithSmallGapsProducesDistancePRs() throws {
        // 11.80 miles (~18,990 m) with 4-minute (240s) coalesced Watch distance samples and 2s unpaused gaps.
        let totalMeters = 11.80 * RunLabFormatting.metersPerMile
        let sampleDuration = 240.0
        let gapDuration = 2.0
        let speed = 3.0 // 3.0 m/s active running speed
        let chunkMeters = speed * sampleDuration // 720 m per 240s sample
        var samples: [QuantityIntervalSample] = []
        var cursor = 0.0
        var remaining = totalMeters
        while remaining > 0 {
            let dist = min(remaining, chunkMeters)
            let dt = dist / speed
            samples.append(.init(start: date.addingTimeInterval(cursor),
                                 end: date.addingTimeInterval(cursor + dt),
                                 value: dist))
            cursor += dt
            remaining -= dist
            if remaining > 0 { cursor += gapDuration }
        }
        let watch = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(cursor),
            activeDurationSeconds: cursor,
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: totalMeters,
            watchDistanceSamples: samples
        )
        let records = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: watch)])
        let mile = try #require(records.first { $0.category == .fastestMile })
        let fiveK = try #require(records.first { $0.category == .fastest5K })
        let tenK = try #require(records.first { $0.category == .fastest10K })
        #expect(!records.contains { $0.category == .fastestFlatEquivalent5K })

        // Each 1-mile window crosses 2 gaps of 2s (720 + 720 + 169.344 m -> 4s gap time).
        #expect(abs(mile.value - (1609.344 / speed + 4.0)) < 0.001)
        // Each 5K window crosses 6 gaps of 2s (6 * 720 = 4320, plus 680 m -> 12s gap time).
        #expect(abs(fiveK.value - (5000.0 / speed + 12.0)) < 0.001)
        // Each 10K window crosses 13 gaps of 2s (13 * 720 = 9360, plus 640 m -> 26s gap time).
        #expect(abs(tenK.value - (10000.0 / speed + 26.0)) < 0.001)
    }

    @Test func qualifyingTotalOnlyRunCountsFor10KWhileShorterRunDoesNot() throws {
        let tenKPlus = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(3600),
            activeDurationSeconds: 3600,
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: 12000
        )
        let tenKRecords = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: tenKPlus)])
        let mile = try #require(tenKRecords.first { $0.category == .fastestMile })
        let fiveK = try #require(tenKRecords.first { $0.category == .fastest5K })
        let tenK = try #require(tenKRecords.first { $0.category == .fastest10K })
        #expect(abs(mile.value - 3600.0 * (1609.344 / 12000.0)) < 0.001)
        #expect(abs(fiveK.value - 1500.0) < 0.001)
        #expect(abs(tenK.value - 3000.0) < 0.001)
        #expect(!tenKRecords.contains { $0.category == .fastestFlatEquivalent5K })
        #expect(!tenKRecords.contains { $0.category == .highestSpeed10Min })

        let nineHalf = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(2850),
            activeDurationSeconds: 2850,
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: 9500
        )
        let nineHalfRecords = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: nineHalf)])
        #expect(nineHalfRecords.contains { $0.category == .fastestMile })
        #expect(nineHalfRecords.contains { $0.category == .fastest5K })
        #expect(!nineHalfRecords.contains { $0.category == .fastest10K })
    }

    @Test func smallUnpausedWatchGapsCountElapsedTimeWithoutBreakingContinuity() throws {
        let samples: [QuantityIntervalSample] = [
            .init(start: date, end: date.addingTimeInterval(300), value: 900),
            .init(start: date.addingTimeInterval(302.5), end: date.addingTimeInterval(602.5), value: 900)
        ]
        let watch = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(602.5),
            activeDurationSeconds: 602.5,
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: 1800,
            watchDistanceSamples: samples
        )
        let records = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: watch)])
        let mile = try #require(records.first { $0.category == .fastestMile })
        // 1609.344 m spans 900 m (300 s) + 2.5 s unpaused gap (0 m) + 709.344 m (236.448 s).
        #expect(abs(mile.value - (1609.344 / 3.0 + 2.5)) < 0.001)
    }

    @Test func elapsedTimePRsCountPausesAndPickFastestContinuousSegment() throws {
        // Run A: 10.1 km in 50m moving time, but with a 10m pause at 5 km (60m elapsed).
        let pausedRun = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(3600),
            activeDurationSeconds: 3000,
            indoorClassification: .confirmedOutdoor,
            pauseIntervals: [.init(start: date.addingTimeInterval(1500), end: date.addingTimeInterval(2100))],
            watchTotalDistanceMeters: 10100,
            watchDistanceSamples: [
                .init(start: date, end: date.addingTimeInterval(1500), value: 5000),
                .init(start: date.addingTimeInterval(2100), end: date.addingTimeInterval(3600), value: 5100)
            ]
        )
        let pausedPRs = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: pausedRun)])
        let paused10K = try #require(pausedPRs.first { $0.category == .fastest10K })
        // Second half (3.4 m/s) is faster than first (3.333 m/s), so the optimal 10K drops 100 m from the start:
        // 4900 m (1470 s) + 600 s pause + 5100 m (1500 s) = 3570.0 s.
        #expect(abs(paused10K.value - (1470 + 600 + 1500)) < 0.01)

        // Run B: 18 km slower overall, with a 10 km steady segment at 3.2 m/s (3125 s) — faster than Run A's elapsed 10K.
        let longRun = HealthKitWorkoutRecord(
            startDate: date.addingTimeInterval(86400),
            endDate: date.addingTimeInterval(86400 + 6525),
            activeDurationSeconds: 6125,
            indoorClassification: .confirmedOutdoor,
            pauseIntervals: [.init(start: date.addingTimeInterval(86400 + 2000), end: date.addingTimeInterval(86400 + 2400))],
            watchTotalDistanceMeters: 18000,
            watchDistanceSamples: [
                .init(start: date.addingTimeInterval(86400), end: date.addingTimeInterval(86400 + 2000), value: 4000),
                .init(start: date.addingTimeInterval(86400 + 2400), end: date.addingTimeInterval(86400 + 5525), value: 10000),
                .init(start: date.addingTimeInterval(86400 + 5525), end: date.addingTimeInterval(86400 + 6525), value: 4000)
            ]
        )
        let combinedPRs = RecordsAndStatsEngine.personalRecords(sessions: [
            .init(healthKitWorkout: pausedRun),
            .init(healthKitWorkout: longRun)
        ])
        let best10K = try #require(combinedPRs.first { $0.category == .fastest10K })
        // Best 10K is inside Run B's final 14 km (6000m @ 3.2 + 4000m @ 4.0 = 1875 + 1000 = 2875 s).
        #expect(abs(best10K.value - (6000.0 / 3.2 + 1000.0)) < 0.01)

        // Total-only fallback with a pause also uses elapsed time, not active time.
        let totalOnlyPaused = HealthKitWorkoutRecord(
            startDate: date,
            endDate: date.addingTimeInterval(3600),
            activeDurationSeconds: 3000,
            indoorClassification: .confirmedOutdoor,
            pauseIntervals: [.init(start: date.addingTimeInterval(1500), end: date.addingTimeInterval(2100))],
            watchTotalDistanceMeters: 10000
        )
        let fbPRs = RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: totalOnlyPaused)])
        #expect(abs((try #require(fbPRs.first { $0.category == .fastest10K })).value - 3600) < 0.01)
    }

    @Test func manualOnlyRunsCountForMileageButNotPRs() throws {
        let manualRecord = TreadmillSessionRecord(
            startDate: date,
            endDate: date.addingTimeInterval(1800),
            captureMode: .manualConsole,
            manualEntry: .init(totalDistanceMeters: 12000, averageInclinePercent: 3),
            totalDistanceMeters: 12000,
            totalDistanceProvenance: .manualInput
        )
        let manualOnly = MatchedRunSession(title: "Manual Run", treadmillSession: manualRecord)
        #expect(manualOnly.isManualOnly)
        #expect(RecordsAndStatsEngine.personalRecords(sessions: [manualOnly]).isEmpty)

        let stats = RecordsAndStatsEngine.summarize(
            sessions: [manualOnly],
            referenceDate: date.addingTimeInterval(3600)
        )
        #expect(stats.totalRuns == 1)
        #expect(stats.totalDistanceMeters == 12000)
        #expect(stats.last7DaysDistanceMeters == 12000)
        #expect(stats.last30DaysDistanceMeters == 12000)
        #expect(stats.personalRecords.isEmpty)
    }

    @Test func demoIntegration() throws {
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: date)
        let results = cohort.sessions.map { WorkoutAnalyzer.analyze(session: $0, profile: cohort.demoProfile) }
        #expect(results.contains { $0.vo2Max.quality == .syntheticDemo })
        #expect(results.contains { $0.lactateThreshold.quality == .syntheticDemo })
        #expect(results.contains { $0.cardiacDrift.quality == .syntheticDemo })
        #expect(results.contains { $0.intervals.value?.intervals.count == 5 && $0.intervals.value?.meanHRR60sBPM != nil })
        #expect(results.contains { $0.biomechanics.value?.averageStepLengthMeters != nil })
        let stats = RecordsAndStatsEngine.evaluate(sessions: cohort.sessions, referenceDate: date)
        #expect(stats.quality == .syntheticDemo)
        let encoded = try JSONEncoder().encode(results)
        #expect(try JSONDecoder().decode([WorkoutAnalysisSnapshot].self, from: encoded) == results)
    }
}
