import Foundation

public struct DemoCohort: Sendable, Equatable {
    public var sessions: [MatchedRunSession]
    public var outdoorVO2Samples: [OutdoorVO2MaxSample]
    public var demoProfile: UserPhysiologyProfile

    public init(
        sessions: [MatchedRunSession],
        outdoorVO2Samples: [OutdoorVO2MaxSample],
        demoProfile: UserPhysiologyProfile
    ) {
        self.sessions = sessions
        self.outdoorVO2Samples = outdoorVO2Samples
        self.demoProfile = demoProfile
    }
}

public struct DemoDatasetGenerator: Sendable {
    private static let mphToMPS = 0.44704
    private static let fullFTMSFeatures = TreadmillFeatureFlags(rawMachineFeatures: (1 << 0) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 12))
    private static let noInclineFTMSFeatures = TreadmillFeatureFlags(rawMachineFeatures: (1 << 0) | (1 << 2) | (1 << 12))
    private static let watchSource = SampleSourceMetadata(
        sourceName: "Apple Watch",
        bundleIdentifier: "com.apple.health.demo.watch",
        deviceModel: "Watch SE",
        isWatch: true
    )

    public init() {}

    public func generateCohort(referenceDate: Date = Date()) -> DemoCohort {
        var rng = SeededGenerator(seed: 0x5255_4E4C_4142_2026)

        let profile = UserPhysiologyProfile(
            ageYears: 17,
            customMaxHeartRateBPM: nil,
            restingHeartRateBPM: 54,
            preferredTreadmillLabel: "Demo Gym FTMS-A"
        )

        let outdoorVO2Samples: [OutdoorVO2MaxSample] = [
            OutdoorVO2MaxSample(id: deterministicUUID(slot: 901), date: daysAgo(40, from: referenceDate), vo2MaxMLKgMin: 49.8, sourceName: "Apple Health (Demo)"),
            OutdoorVO2MaxSample(id: deterministicUUID(slot: 902), date: daysAgo(28, from: referenceDate), vo2MaxMLKgMin: 50.4, sourceName: "Apple Health (Demo)"),
            OutdoorVO2MaxSample(id: deterministicUUID(slot: 903), date: daysAgo(15, from: referenceDate), vo2MaxMLKgMin: 51.1, sourceName: "Apple Health (Demo)"),
            OutdoorVO2MaxSample(id: deterministicUUID(slot: 904), date: daysAgo(4, from: referenceDate), vo2MaxMLKgMin: 51.6, sourceName: "Apple Health (Demo)")
        ]

        let sessions: [MatchedRunSession] = [
            buildRollingHills5K(referenceDate: referenceDate, rng: &rng),
            buildMultiStageProgressionTest(referenceDate: referenceDate, rng: &rng),
            buildThresholdIntervals(referenceDate: referenceDate, rng: &rng),
            buildSteadyBaseDriftRun(referenceDate: referenceDate, rng: &rng),
            buildIncrementalRampTest(referenceDate: referenceDate, rng: &rng),
            buildLongEndurance10_5K(referenceDate: referenceDate, rng: &rng),
            buildFastTempo20Min(referenceDate: referenceDate, rng: &rng),
            buildBLEDropoutAndResetRun(referenceDate: referenceDate, rng: &rng),
            buildMissingInclineRun(referenceDate: referenceDate, rng: &rng),
            buildManualConsoleRun(referenceDate: referenceDate, rng: &rng),
            buildUnmatchedWatchOnlyRun(referenceDate: referenceDate, rng: &rng),
            buildAgreementPilotRun(slot: 12, daysAgoCount: 31, title: "Agreement Pilot — Easy (5.4 mph)", speedMPH: 5.4, watchDeltaFraction: -0.018, durationSeconds: 1500, targetHR: 134, cadenceSPM: 166, referenceDate: referenceDate, rng: &rng),
            buildAgreementPilotRun(slot: 13, daysAgoCount: 35, title: "Agreement Pilot — Moderate (6.5 mph)", speedMPH: 6.5, watchDeltaFraction: -0.041, durationSeconds: 1500, targetHR: 151, cadenceSPM: 173, referenceDate: referenceDate, rng: &rng),
            buildAgreementPilotRun(slot: 14, daysAgoCount: 39, title: "Agreement Pilot — Fast (7.6 mph)", speedMPH: 7.6, watchDeltaFraction: -0.065, durationSeconds: 1200, targetHR: 168, cadenceSPM: 180, referenceDate: referenceDate, rng: &rng),
            activityExample(.walking, .confirmedIndoor, slot: 15, distance: 2470, calories: 152, referenceDate: referenceDate),
            activityExample(.cycling, .confirmedOutdoor, slot: 16, distance: 11640, calories: 228, referenceDate: referenceDate),
            activityExample(.other("Strength Training"), .unknown, slot: 17, distance: nil, calories: 128, referenceDate: referenceDate),
            activityExample(.running, .confirmedOutdoor, slot: 18, distance: 5120, calories: 305, referenceDate: referenceDate)
        ]

        return DemoCohort(
            sessions: sessions,
            outdoorVO2Samples: outdoorVO2Samples,
            demoProfile: profile
        )
    }

    // 1. Rolling Hills 5K (1 day ago): 5.02 km, ~26:50 actual -> ~24:40 flat-equivalent
    private func activityExample(_ activity: WorkoutActivity, _ location: IndoorClassification, slot: Int,
                                 distance: Double?, calories: Double, referenceDate: Date) -> MatchedRunSession {
        let start = referenceDate.addingTimeInterval(-Double(slot - 14) * 39600)
        let duration = 1800.0
        func incline(_ t: Double) -> Double { t < 180 || t >= 1620 ? 1 : (t < 720 ? 4 : (t < 1260 ? 7 : 3)) }
        var watch = buildHealthKitRecord(id: deterministicUUID(slot: 700 + slot), start: start,
                                         duration: duration, watchTotalDistance: distance ?? 0,
                                         cadenceSPM: activity == .walking ? 113 : 168) { t in
            let base = activity == .running ? 150.0 : (activity == .cycling ? 135.0 : 110.0)
            let effort = activity == .walking ? 3.7 * incline(max(0, t - 40)) : 12 * sin(t / 47)
            return max(96, base + effort - 21 * exp(-t / 76) + 3 * sin(t / 13) + 1.8 * sin(t / 4))
        }
        watch.activity = activity
        watch.indoorClassification = location
        watch.activeKilocalories = calories
        watch.watchTotalDistanceMeters = distance
        if !activity.isFootActivity {
            watch.stepCountSamples = []
            watch.watchDistanceSamples = []
        }
        var session = MatchedRunSession(id: deterministicUUID(slot: slot), healthKitWorkout: watch,
                                        isDemo: true, createdAt: start, updatedAt: start)
        if activity == .walking, let distance {
            let samples = buildTreadmillSamples(start: start, duration: duration, stepSeconds: 2,
                scaleToTotalDistance: distance, speed: { $0 < 180 || $0 >= 1620 ? 1.15 : 1.43 }, incline: incline)
            var belt = buildTreadmillRecord(id: deterministicUUID(slot: 600 + slot), start: start, duration: duration,
                label: "Demo treadmill", features: Self.fullFTMSFeatures, samples: samples, totalDistance: distance)
            belt.activity = activity
            session.treadmillSession = belt
            session.matchMetadata = SessionMatcher.confirmMatch(workout: watch, treadmill: belt, confirmedAt: start).matchMetadata
        }
        session.title = session.activityTitle
        return session
    }

    private func buildRollingHills5K(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1610 // 26:50
        let totalDistance = 5020.0
        let avgSpeed = totalDistance / duration
        let start = daysAgo(1, from: referenceDate).addingTimeInterval(-duration)

        func inclineAt(_ t: TimeInterval) -> Double {
            let p = t / duration
            if p < 0.08 { return 0.0 }
            if p < 0.24 { return 3.2 * sin(.pi * (p - 0.08) / 0.16) }
            if p < 0.34 { return 0.5 }
            if p < 0.56 { return 5.5 * sin(.pi * (p - 0.34) / 0.22) }
            if p < 0.66 { return 0.0 }
            if p < 0.88 { return 4.2 * sin(.pi * (p - 0.66) / 0.22) }
            return 0.0
        }

        func speedAt(_ t: TimeInterval) -> Double {
            let grade = inclineAt(t)
            let raw = avgSpeed * (1.03 - 0.015 * grade)
            return max(2.6, min(3.5, raw))
        }

        func hrAt(_ t: TimeInterval, rng: inout SeededGenerator) -> Double {
            let grade = inclineAt(t)
            let warmup = min(1.0, t / 90.0)
            let base = 148.0 + warmup * 10.0 + grade * 3.1 + (t / duration) * 4.5
            return clampHR(base + rng.nextSigned() * 1.4)
        }

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 2,
            scaleToTotalDistance: totalDistance,
            speed: speedAt,
            incline: inclineAt
        )
        let watchDist = totalDistance * 0.968
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 101),
            start: start,
            duration: duration,
            watchTotalDistance: watchDist,
            cadenceSPM: 174,
            hr: { t in hrAt(t, rng: &rng) }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 201),
            start: start,
            duration: duration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 1),
            title: "Rolling Hills 5K",
            notes: "Synthetic demo run: 5.02 km with rolling 0–5.5% hills.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 2. Multi-Stage Aerobic Progression Test (3 days ago): 4 clean 4-min flat stages
    private func buildMultiStageProgressionTest(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let stages: [(speedMPH: Double, steadyHR: Double, duration: TimeInterval)] = [
            (5.5, 132.0, 240),
            (6.2, 146.0, 240),
            (7.0, 160.0, 240),
            (7.8, 173.0, 240)
        ]
        return buildStagedRun(
            sessionSlot: 2,
            hkSlot: 102,
            tmSlot: 202,
            daysAgoCount: 3,
            title: "Multi-Stage Aerobic Progression Test",
            notes: "Synthetic demo: 4 × 4 min flat stages (5.5, 6.2, 7.0, 7.8 mph) for submax VO2max extrapolation.",
            stages: stages,
            watchDeltaFraction: -0.031,
            cadenceBaseSPM: 168,
            referenceDate: referenceDate,
            rng: &rng
        )
    }

    // 3. 5x2-Min Threshold Speed Intervals (5 days ago)
    private func buildThresholdIntervals(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let warmup: TimeInterval = 240
        let workDur: TimeInterval = 120
        let recDur: TimeInterval = 120
        let cooldown: TimeInterval = 120
        let repSpeedsMPH: [Double] = [7.9, 8.0, 8.1, 8.2, 8.2]
        let duration = warmup + Double(repSpeedsMPH.count) * (workDur + recDur) + cooldown
        let start = daysAgo(5, from: referenceDate).addingTimeInterval(-duration)

        func speedAt(_ t: TimeInterval) -> Double {
            if t < warmup { return 5.5 * Self.mphToMPS }
            let afterWarmup = t - warmup
            let blockDur = workDur + recDur
            let repIdx = Int(afterWarmup / blockDur)
            if repIdx >= repSpeedsMPH.count { return 5.0 * Self.mphToMPS }
            let inBlock = afterWarmup - Double(repIdx) * blockDur
            if inBlock < workDur {
                return repSpeedsMPH[repIdx] * Self.mphToMPS
            }
            return 5.2 * Self.mphToMPS
        }

        // Precompute realistic HR trace with crisp ~28–33 bpm HRR-60s drops during recoveries
        var hrBy5s: [Double] = []
        var currentHR = 112.0
        var t: TimeInterval = 0
        while t <= duration {
            let target: Double
            if t < warmup {
                target = 136.0
            } else {
                let afterWarmup = t - warmup
                let blockDur = workDur + recDur
                let repIdx = Int(afterWarmup / blockDur)
                if repIdx >= repSpeedsMPH.count {
                    target = 132.0
                } else {
                    let inBlock = afterWarmup - Double(repIdx) * blockDur
                    if inBlock < workDur {
                        let repPeak = 175.0 + Double(repIdx) * 2.8
                        let ramp = min(1.0, inBlock / 55.0)
                        target = 148.0 + (repPeak - 148.0) * ramp
                    } else {
                        let recElapsed = inBlock - workDur
                        let dropPeak = 175.0 + Double(repIdx) * 2.8
                        let hrr60 = 29.0 + Double(repIdx % 2) * 3.0
                        let decay = min(1.0, recElapsed / 60.0)
                        target = dropPeak - hrr60 * decay - max(0.0, recElapsed - 60.0) * 0.14
                    }
                }
            }
            currentHR = currentHR * 0.25 + target * 0.75
            hrBy5s.append(clampHR(currentHR + rng.nextSigned() * 0.9))
            t += 5
        }

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 2,
            scaleToTotalDistance: nil,
            speed: speedAt,
            incline: { _ in 0.5 }
        )
        let totalDistance = tmSamples.last?.cumulativeDistanceMeters ?? 0
        let watchDist = totalDistance * 0.958
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 103),
            start: start,
            duration: duration,
            watchTotalDistance: watchDist,
            cadenceSPM: 176,
            hr: { elapsed in
                let idx = min(hrBy5s.count - 1, max(0, Int((elapsed / 5.0).rounded())))
                return hrBy5s[idx]
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 203),
            start: start,
            duration: duration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 3),
            title: "5×2-Min Threshold Intervals",
            notes: "Synthetic demo: 5 × 2 min @ 7.9–8.2 mph with 2 min jog recoveries and ~30 bpm HRR-60s drops.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 4. Steady 30-Min Aerobic Base Run (7 days ago): 6.0 mph, 1.0%, +4.2% cardiac drift
    private func buildSteadyBaseDriftRun(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1800
        let speed = 6.0 * Self.mphToMPS
        let totalDistance = speed * duration
        let start = daysAgo(7, from: referenceDate).addingTimeInterval(-duration)

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 5,
            scaleToTotalDistance: totalDistance,
            speed: { _ in speed },
            incline: { _ in 1.0 }
        )
        let watchDist = totalDistance * 0.972
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 104),
            start: start,
            duration: duration,
            watchTotalDistance: watchDist,
            cadenceSPM: 170,
            hr: { elapsed in
                // Early half mean ≈ 146.0 bpm, late half mean ≈ 152.1 bpm (+4.2% drift)
                let frac = elapsed / duration
                let base = 142.9 + frac * 12.3
                return clampHR(base + sin(elapsed / 95.0) * 0.6 + rng.nextSigned() * 0.7)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 204),
            start: start,
            duration: duration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 4),
            title: "Steady 30-Min Aerobic Base",
            notes: "Synthetic demo: constant 6.0 mph at 1.0% incline with +4.2% cardiac drift.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 5. Incremental 6-Stage Ramp Test (10 days ago): HR deflection plateau above 7.6 mph / ~172 bpm
    private func buildIncrementalRampTest(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let stages: [(speedMPH: Double, steadyHR: Double, duration: TimeInterval)] = [
            (5.2, 128.0, 180),
            (6.0, 143.0, 180),
            (6.8, 158.0, 180),
            (7.6, 172.0, 180),
            (8.4, 180.0, 180),
            (9.2, 185.0, 180)
        ]
        return buildStagedRun(
            sessionSlot: 5,
            hkSlot: 105,
            tmSlot: 205,
            daysAgoCount: 10,
            title: "Incremental 6-Stage Ramp Test",
            notes: "Synthetic demo: 6 × 3 min flat ramp (5.2–9.2 mph) showing HR deflection above 7.6 mph / ~172 bpm.",
            stages: stages,
            watchDeltaFraction: -0.044,
            cadenceBaseSPM: 169,
            referenceDate: referenceDate,
            rng: &rng
        )
    }

    // 6. Long Endurance 10.5K Run (13 days ago): 62-min steady + mild 1–2% rollers
    private func buildLongEndurance10_5K(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 3720
        let totalDistance = 10_500.0
        let avgSpeed = totalDistance / duration
        let start = daysAgo(13, from: referenceDate).addingTimeInterval(-duration)

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 5,
            scaleToTotalDistance: totalDistance,
            speed: { t in avgSpeed * (0.985 + 0.03 * sin(t / 600.0)) },
            incline: { t in 1.5 + 0.5 * sin(t / 310.0) }
        )
        let watchDist = totalDistance * 0.964
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 106),
            start: start,
            duration: duration,
            watchTotalDistance: watchDist,
            cadenceSPM: 171,
            hr: { t in
                let base = 147.0 + (t / duration) * 9.0 + sin(t / 310.0) * 2.2
                return clampHR(base + rng.nextSigned() * 1.1)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 206),
            start: start,
            duration: duration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 6),
            title: "Long Endurance 10.5K",
            notes: "Synthetic demo: 62-min steady aerobic endurance run with mild 1–2% incline rollers.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 7. Fast 20-Min Tempo Run (16 days ago): 7.4 mph, 0.5% incline, ~84% HRmax
    private func buildFastTempo20Min(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1200
        let speed = 7.4 * Self.mphToMPS
        let totalDistance = speed * duration
        let start = daysAgo(16, from: referenceDate).addingTimeInterval(-duration)

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 2,
            scaleToTotalDistance: totalDistance,
            speed: { _ in speed },
            incline: { _ in 0.5 }
        )
        let watchDist = totalDistance * 0.946
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 107),
            start: start,
            duration: duration,
            watchTotalDistance: watchDist,
            cadenceSPM: 179,
            hr: { t in
                let warmup = min(1.0, t / 75.0)
                let base = 152.0 + warmup * 13.0 + (t / duration) * 4.0
                return clampHR(base + rng.nextSigned() * 0.9)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 207),
            start: start,
            duration: duration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 7),
            title: "Fast 20-Min Tempo Run",
            notes: "Synthetic demo: sustained 7.4 mph tempo at 0.5% incline (~84% HRmax).",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 8. BLE Dropout & Counter-Reset Run (19 days ago): 30s BLE interruption gap + counter reset
    private func buildBLEDropoutAndResetRun(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1500
        let gapStartOffset: TimeInterval = 720
        let gapEndOffset: TimeInterval = 750
        let speed = 6.2 * Self.mphToMPS
        let totalDistance = speed * duration
        let start = daysAgo(19, from: referenceDate).addingTimeInterval(-duration)

        var tmSamples: [TreadmillSample] = []
        var cumulative = 0.0
        var elapsed: TimeInterval = 0
        while elapsed <= duration {
            if elapsed > gapStartOffset && elapsed < gapEndOffset {
                elapsed += 5
                continue
            }
            if elapsed > 0 {
                cumulative += speed * 5.0
            }
            tmSamples.append(TreadmillSample(
                timestamp: start.addingTimeInterval(elapsed),
                elapsedMonotonicSeconds: elapsed,
                speedMetersPerSecond: speed,
                inclinePercent: 0.5,
                cumulativeDistanceMeters: cumulative,
                elapsedTreadmillSeconds: elapsed >= gapEndOffset ? elapsed - gapEndOffset : elapsed,
                qualityFlag: .good,
                distanceProvenance: .treadmillMeasured
            ))
            elapsed += 5
        }

        let gapWindow = TimeIntervalWindow(
            start: start.addingTimeInterval(gapStartOffset),
            end: start.addingTimeInterval(gapEndOffset)
        )
        let resetDate = start.addingTimeInterval(gapEndOffset)

        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 108),
            start: start,
            duration: duration,
            watchTotalDistance: totalDistance * 0.966,
            cadenceSPM: 171,
            hr: { t in
                clampHR(144.0 + (t / duration) * 6.0 + rng.nextSigned() * 1.0)
            }
        )
        let tm = TreadmillSessionRecord(
            id: deterministicUUID(slot: 208),
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            captureMode: .syntheticDemo,
            machineLabel: "Demo Gym FTMS-B",
            featureFlags: Self.fullFTMSFeatures,
            samples: tmSamples,
            interruptionIntervals: [gapWindow],
            counterResetTimestamps: [resetDate],
            totalDistanceMeters: cumulative,
            totalDistanceProvenance: .treadmillMeasured,
            parserWarnings: ["Recovered from 30s BLE interruption and counter reset at 12:30."]
        )
        let movingIntervals = [
            TimeIntervalWindow(start: start, end: gapWindow.start),
            TimeIntervalWindow(start: gapWindow.end, end: start.addingTimeInterval(duration))
        ]
        let match = SessionMatchMetadata(
            overlapSeconds: duration,
            overlapRatio: 1.0,
            clockOffsetSeconds: 0,
            userConfirmed: true,
            confirmedAt: start.addingTimeInterval(duration + 60),
            matchedMovingIntervals: movingIntervals,
            warnings: ["30s treadmill BLE dropout shaded honestly in charts."]
        )
        return MatchedRunSession(
            id: deterministicUUID(slot: 8),
            title: "BLE Dropout & Counter-Reset Run",
            notes: "Synthetic demo: 30-second BLE gap and hardware distance counter reset mid-run.",
            healthKitWorkout: hk,
            treadmillSession: tm,
            matchMetadata: match,
            isDemo: true,
            createdAt: start,
            updatedAt: referenceDate
        )
    }

    // 9. Missing-Incline Treadmill Run (22 days ago): inclinePercent = nil throughout
    private func buildMissingInclineRun(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1680
        let speed = 6.4 * Self.mphToMPS
        let totalDistance = speed * duration
        let start = daysAgo(22, from: referenceDate).addingTimeInterval(-duration)

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: duration,
            stepSeconds: 5,
            scaleToTotalDistance: totalDistance,
            speed: { _ in speed },
            incline: { _ in nil }
        )
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 109),
            start: start,
            duration: duration,
            watchTotalDistance: totalDistance * 0.962,
            cadenceSPM: 172,
            hr: { t in
                clampHR(148.0 + (t / duration) * 5.0 + rng.nextSigned() * 1.1)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 209),
            start: start,
            duration: duration,
            label: "Demo Hotel Treadmill (No Incline)",
            features: Self.noInclineFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance,
            warnings: ["Incline characteristic unavailable (0x7FFF sentinel); flat-equivalent and ACSM VO2 withheld."]
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 9),
            title: "Missing-Incline Treadmill Run",
            notes: "Synthetic demo: speed and distance recorded with inclinePercent = nil throughout.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 10. Watch-Only + Manual Console Entry (25 days ago): 5.00 km console vs 4.78 km Watch (-4.4%)
    private func buildManualConsoleRun(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1800
        let consoleDistance = 5000.0
        let watchDistance = 4780.0 // -4.4%
        let start = daysAgo(25, from: referenceDate).addingTimeInterval(-duration)

        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 110),
            start: start,
            duration: duration,
            watchTotalDistance: watchDistance,
            cadenceSPM: 170,
            hr: { t in
                clampHR(149.0 + (t / duration) * 5.5 + rng.nextSigned() * 1.2)
            }
        )
        let manual = ManualConsoleEntry(
            totalDistanceMeters: consoleDistance,
            averageInclinePercent: 1.0,
            constantSpeedMetersPerSecond: nil,
            isConfirmedConstantWorkload: false,
            machineLabel: "Demo Gym Manual Console",
            calibrationNotes: "BME note: fan on, no rail use, normal arm swing.",
            fanOn: true,
            railUseNoted: false,
            enteredAt: start.addingTimeInterval(duration + 180)
        )
        let tm = TreadmillSessionRecord(
            id: deterministicUUID(slot: 210),
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            captureMode: .manualConsole,
            machineLabel: "Demo Gym Manual Console",
            samples: [],
            manualEntry: manual,
            totalDistanceMeters: consoleDistance,
            totalDistanceProvenance: .manualInput
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: 10),
            title: "Manual Console Entry — 5.00 km",
            notes: "Synthetic demo: manual console 5.00 km vs Watch 4.78 km (−4.4%), fan on, no rail use.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    // 11. Unmatched Watch-Only Indoor Run (28 days ago)
    private func buildUnmatchedWatchOnlyRun(referenceDate: Date, rng: inout SeededGenerator) -> MatchedRunSession {
        let duration: TimeInterval = 1440
        let watchDistance = 3680.0
        let start = daysAgo(28, from: referenceDate).addingTimeInterval(-duration)

        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 111),
            start: start,
            duration: duration,
            watchTotalDistance: watchDistance,
            cadenceSPM: 167,
            hr: { t in
                clampHR(141.0 + (t / duration) * 4.0 + rng.nextSigned() * 1.1)
            }
        )
        return MatchedRunSession(
            id: deterministicUUID(slot: 11),
            title: "Unmatched Watch-Only Run",
            notes: "Synthetic demo: indoor workout awaiting manual console entry or treadmill match.",
            healthKitWorkout: hk,
            treadmillSession: nil,
            matchMetadata: nil,
            isDemo: true,
            createdAt: start,
            updatedAt: referenceDate
        )
    }

    // 12–14. Controlled Speed-Agreement Pilot Runs
    private func buildAgreementPilotRun(
        slot: Int,
        daysAgoCount: Int,
        title: String,
        speedMPH: Double,
        watchDeltaFraction: Double,
        durationSeconds: TimeInterval,
        targetHR: Double,
        cadenceSPM: Double,
        referenceDate: Date,
        rng: inout SeededGenerator
    ) -> MatchedRunSession {
        let speed = speedMPH * Self.mphToMPS
        let tmDistance = speed * durationSeconds
        let watchDistance = tmDistance * (1.0 + watchDeltaFraction)
        let start = daysAgo(daysAgoCount, from: referenceDate).addingTimeInterval(-durationSeconds)

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: durationSeconds,
            stepSeconds: 5,
            scaleToTotalDistance: tmDistance,
            speed: { _ in speed },
            incline: { _ in 1.0 }
        )
        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: 100 + slot),
            start: start,
            duration: durationSeconds,
            watchTotalDistance: watchDistance,
            cadenceSPM: cadenceSPM,
            hr: { t in
                let warmup = min(1.0, t / 90.0)
                let base = (targetHR - 12.0) + warmup * 12.0 + (t / durationSeconds) * 2.5
                return clampHR(base + rng.nextSigned() * 0.8)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: 200 + slot),
            start: start,
            duration: durationSeconds,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: tmDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: slot),
            title: title,
            notes: "Synthetic demo: controlled steady pilot run for Watch-vs-treadmill agreement analysis.",
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    private func buildStagedRun(
        sessionSlot: Int,
        hkSlot: Int,
        tmSlot: Int,
        daysAgoCount: Int,
        title: String,
        notes: String,
        stages: [(speedMPH: Double, steadyHR: Double, duration: TimeInterval)],
        watchDeltaFraction: Double,
        cadenceBaseSPM: Double,
        referenceDate: Date,
        rng: inout SeededGenerator
    ) -> MatchedRunSession {
        let totalDuration = stages.reduce(0.0) { $0 + $1.duration }
        let start = daysAgo(daysAgoCount, from: referenceDate).addingTimeInterval(-totalDuration)

        func stageAt(_ t: TimeInterval) -> (index: Int, offset: TimeInterval, stage: (speedMPH: Double, steadyHR: Double, duration: TimeInterval)) {
            var remaining = t
            for (index, stage) in stages.enumerated() {
                if remaining < stage.duration || index == stages.count - 1 {
                    return (index, max(0, min(remaining, stage.duration)), stage)
                }
                remaining -= stage.duration
            }
            let last = stages.count - 1
            return (last, stages[last].duration, stages[last])
        }

        let tmSamples = buildTreadmillSamples(
            start: start,
            duration: totalDuration,
            stepSeconds: 2,
            scaleToTotalDistance: nil,
            speed: { t in stageAt(t).stage.speedMPH * Self.mphToMPS },
            incline: { _ in 0.0 }
        )
        let totalDistance = tmSamples.last?.cumulativeDistanceMeters ?? 0
        let watchDistance = totalDistance * (1.0 + watchDeltaFraction)

        let hk = buildHealthKitRecord(
            id: deterministicUUID(slot: hkSlot),
            start: start,
            duration: totalDuration,
            watchTotalDistance: watchDistance,
            cadenceSPM: cadenceBaseSPM + Double(stages.count),
            hr: { t in
                let info = stageAt(t)
                let previousHR = info.index == 0 ? 116.0 : stages[info.index - 1].steadyHR
                let ramp = min(1.0, info.offset / 45.0)
                let value = previousHR + (info.stage.steadyHR - previousHR) * ramp
                return clampHR(value + rng.nextSigned() * 0.5)
            }
        )
        let tm = buildTreadmillRecord(
            id: deterministicUUID(slot: tmSlot),
            start: start,
            duration: totalDuration,
            label: "Demo Gym FTMS-A",
            features: Self.fullFTMSFeatures,
            samples: tmSamples,
            totalDistance: totalDistance
        )
        return buildMatchedSession(
            id: deterministicUUID(slot: sessionSlot),
            title: title,
            notes: notes,
            hk: hk,
            tm: tm,
            referenceDate: referenceDate
        )
    }

    private func buildTreadmillSamples(
        start: Date,
        duration: TimeInterval,
        stepSeconds: TimeInterval,
        scaleToTotalDistance: Double?,
        speed: (TimeInterval) -> Double,
        incline: (TimeInterval) -> Double?
    ) -> [TreadmillSample] {
        var rawDistances: [Double] = [0]
        var speeds: [Double] = [speed(0)]
        var inclines: [Double?] = [incline(0)]
        var times: [TimeInterval] = [0]

        var cumulative = 0.0
        var t = stepSeconds
        while t <= duration {
            let s = speed(t)
            cumulative += s * stepSeconds
            times.append(t)
            speeds.append(s)
            inclines.append(incline(t))
            rawDistances.append(cumulative)
            t += stepSeconds
        }

        let scale: Double
        if let target = scaleToTotalDistance, cumulative > 0 {
            scale = target / cumulative
        } else {
            scale = 1.0
        }

        var samples: [TreadmillSample] = []
        samples.reserveCapacity(times.count)
        for i in times.indices {
            let elapsed = times[i]
            samples.append(TreadmillSample(
                timestamp: start.addingTimeInterval(elapsed),
                elapsedMonotonicSeconds: elapsed,
                speedMetersPerSecond: speeds[i] * scale,
                inclinePercent: inclines[i],
                cumulativeDistanceMeters: rawDistances[i] * scale,
                elapsedTreadmillSeconds: elapsed,
                qualityFlag: .good,
                distanceProvenance: .treadmillMeasured
            ))
        }
        return samples
    }

    private func buildHealthKitRecord(
        id: UUID,
        start: Date,
        duration: TimeInterval,
        watchTotalDistance: Double,
        cadenceSPM: Double,
        hr: (TimeInterval) -> Double
    ) -> HealthKitWorkoutRecord {
        var hrSamples: [HeartRateSample] = []
        var elapsed: TimeInterval = 0
        while elapsed <= duration {
            hrSamples.append(HeartRateSample(
                timestamp: start.addingTimeInterval(elapsed),
                bpm: hr(elapsed),
                source: Self.watchSource
            ))
            elapsed += 5
        }

        let intervalStep: TimeInterval = 10
        let intervalCount = max(1, Int((duration / intervalStep).rounded(.down)))
        let distancePerInterval = watchTotalDistance / Double(intervalCount)
        let stepsPerInterval = (cadenceSPM / 60.0) * intervalStep

        var distSamples: [QuantityIntervalSample] = []
        var stepSamples: [QuantityIntervalSample] = []
        for idx in 0..<intervalCount {
            let s = start.addingTimeInterval(Double(idx) * intervalStep)
            let e = start.addingTimeInterval(min(duration, Double(idx + 1) * intervalStep))
            distSamples.append(QuantityIntervalSample(start: s, end: e, value: distancePerInterval, source: Self.watchSource))
            stepSamples.append(QuantityIntervalSample(start: s, end: e, value: stepsPerInterval, source: Self.watchSource))
        }

        return HealthKitWorkoutRecord(
            id: id,
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            activeDurationSeconds: duration,
            indoorClassification: .confirmedIndoor,
            source: Self.watchSource,
            watchTotalDistanceMeters: watchTotalDistance,
            watchDistanceSamples: distSamples,
            heartRateSamples: hrSamples,
            stepCountSamples: stepSamples,
            lastSyncedAt: start.addingTimeInterval(duration)
        )
    }

    private func buildTreadmillRecord(
        id: UUID,
        start: Date,
        duration: TimeInterval,
        label: String,
        features: TreadmillFeatureFlags,
        samples: [TreadmillSample],
        totalDistance: Double,
        warnings: [String] = []
    ) -> TreadmillSessionRecord {
        TreadmillSessionRecord(
            id: id,
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            captureMode: .syntheticDemo,
            machineLabel: label,
            featureFlags: features,
            samples: samples,
            totalDistanceMeters: totalDistance,
            totalDistanceProvenance: .treadmillMeasured,
            parserWarnings: warnings
        )
    }

    private func buildMatchedSession(
        id: UUID,
        title: String,
        notes: String,
        hk: HealthKitWorkoutRecord,
        tm: TreadmillSessionRecord,
        referenceDate: Date
    ) -> MatchedRunSession {
        let moving = TimeIntervalWindow(start: max(hk.startDate, tm.startDate), end: min(hk.endDate, tm.endDate))
        let match = SessionMatchMetadata(
            overlapSeconds: moving.duration,
            overlapRatio: 1.0,
            clockOffsetSeconds: 0,
            userConfirmed: true,
            confirmedAt: moving.end.addingTimeInterval(60),
            matchedMovingIntervals: [moving]
        )
        return MatchedRunSession(
            id: id,
            title: title,
            notes: notes,
            healthKitWorkout: hk,
            treadmillSession: tm,
            matchMetadata: match,
            isDemo: true,
            createdAt: hk.startDate,
            updatedAt: referenceDate
        )
    }

    private func daysAgo(_ days: Int, from referenceDate: Date) -> Date {
        referenceDate.addingTimeInterval(-Double(days) * 86_400.0)
    }

    private func clampHR(_ bpm: Double) -> Double {
        min(198.0, max(95.0, (bpm * 10.0).rounded() / 10.0))
    }

    private func deterministicUUID(slot: Int) -> UUID {
        let hex = String(format: "%012x", max(0, slot))
        return UUID(uuidString: "00000000-0000-4000-8000-\(hex)")!
    }
}

private struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Returns a deterministic value in [-1.0, 1.0].
    mutating func nextSigned() -> Double {
        let unit = Double(nextUInt64() >> 11) / Double(1 << 53)
        return unit * 2.0 - 1.0
    }
}
