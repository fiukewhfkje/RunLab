import Foundation
import Testing
@testable import RunLabCore

@Suite("SplitCalculator")
struct SplitCalculatorTests {
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func splitTimesPreserveWholeSecondsAcrossRows() {
        #expect(RunLabFormatting.splitTimes([561.94, 587.78, 25.71]) == ["9:22", "9:48", "0:25"])
        #expect(RunLabFormatting.splitTimes([]).isEmpty)
        #expect(RunLabFormatting.splitTimes([59.9]) == ["0:59"])
    }

    @Test func watchDistanceIncludesActiveTimeBeforeAndAfterSamples() throws {
        func at(_ seconds: Double) -> Date { baseDate.addingTimeInterval(seconds) }
        var watch = HealthKitWorkoutRecord(startDate: baseDate, endDate: at(650),
            pauseIntervals: [.init(start: at(315), end: at(363))], watchTotalDistanceMeters: 2000,
            watchDistanceSamples: [.init(start: at(4), end: at(300), value: 1000),
                                   .init(start: at(300), end: at(315), value: 50),
                                   .init(start: at(363), end: at(649), value: 950)])
        func splits() throws -> [WorkoutSplit] {
            try #require(SplitCalculator.compute(session: .init(healthKitWorkout: watch), units: .metric)).splits
        }
        #expect(try splits().map(\.durationSeconds) == [300, 302])
        watch.watchTotalDistanceMeters = 2500
        #expect(try splits().map(\.durationSeconds) == [296, 301])
    }

    private func treadmillRun(
        duration: Int,
        speedAt: (Int) -> Double = { _ in 3.0 },
        gradeAt: (Int) -> Double? = { _ in 1.0 },
        hrAt: (Int) -> Double? = { _ in 150.0 },
        pauses: [TimeIntervalWindow] = [],
        interruptions: [TimeIntervalWindow] = [],
        gapRange: Range<Int>? = nil,
        step: Int = 5
    ) -> MatchedRunSession {
        let end = baseDate.addingTimeInterval(Double(duration))
        var samples: [TreadmillSample] = []
        var hearts: [HeartRateSample] = []
        var distance = 0.0

        for t in stride(from: 0, through: duration, by: step) {
            let ts = baseDate.addingTimeInterval(Double(t))
            if let gapRange, gapRange.contains(t) {
                continue
            }
            let inPause = pauses.contains { $0.start <= ts && ts < $0.end }
            let inInterruption = interruptions.contains { $0.start <= ts && ts < $0.end }
            if !inInterruption {
                let spd = inPause ? 0.0 : speedAt(t)
                samples.append(TreadmillSample(
                    timestamp: ts,
                    elapsedMonotonicSeconds: Double(t),
                    speedMetersPerSecond: spd,
                    inclinePercent: gradeAt(t),
                    cumulativeDistanceMeters: distance
                ))
                if t < duration && !inPause {
                    distance += spd * Double(step)
                }
            }
            if let bpm = hrAt(t) {
                hearts.append(HeartRateSample(timestamp: ts, bpm: bpm))
            }
        }

        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: end,
            pauseIntervals: pauses,
            watchTotalDistanceMeters: distance * 0.96,
            heartRateSamples: hearts
        )
        let belt = TreadmillSessionRecord(
            startDate: baseDate,
            endDate: end,
            captureMode: .ftmsLive,
            samples: samples,
            interruptionIntervals: interruptions,
            totalDistanceMeters: distance
        )
        return MatchedRunSession(healthKitWorkout: watch, treadmillSession: belt)
    }

    @Test func appPausesAreNotSignalGapsInStandaloneWalk() throws {
        let pauses = [10.25, 25.25].map {
            TimeIntervalWindow(start: baseDate.addingTimeInterval($0), end: baseDate.addingTimeInterval($0 + 6.1))
        }
        var belt = try #require(treadmillRun(duration: 40, interruptions: pauses, step: 1).treadmillSession)
        belt.manualPauseIntervals = pauses
        belt.totalDistanceMeters = 84
        let session = MatchedRunSession(healthKitWorkout: nil, treadmillSession: belt)
        let result = try #require(SplitCalculator.compute(session: session, units: .imperial))
        let split = try #require(result.splits.first)
        #expect(result.hasAnyPauses && !result.hasAnyGaps)
        #expect(result.note == nil)
        #expect(split.durationSeconds == session.activeDurationSeconds)
        #expect(split.distanceMeters == 84)
        belt.manualPauseIntervals = [pauses[0]]
        let dropped = MatchedRunSession(healthKitWorkout: nil, treadmillSession: belt)
        #expect(SplitCalculator.compute(session: dropped, units: .imperial)?.hasAnyGaps == true)
    }

    @Test func exactMetricSplitsNoBogusPartial() throws {
        // 5000 m at 2.5 m/s over 2000s -> exactly 5 full 1km splits, no partial
        let session = treadmillRun(
            duration: 2000,
            speedAt: { _ in 2.5 },
            gradeAt: { t in t < 1000 ? 0.0 : 2.0 },
            hrAt: { t in t < 1000 ? 140.0 : 160.0 }
        )
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 5)
        #expect(result.provenance == .treadmillMeasured)
        #expect(!result.hasAnyPauses)
        #expect(!result.hasAnyGaps)
        #expect(!result.isIncompleteCoverage)
        #expect(result.splits.allSatisfy { !$0.isPartial })
        #expect(abs(result.splits[0].durationSeconds - 400.0) < 0.01)
        #expect(abs(result.splits[0].averageSpeedMetersPerSecond! - 2.5) < 0.001)
        #expect(abs(result.splits[0].averageInclinePercent! - 0.0) < 0.01)
        #expect(abs(result.splits[0].averageHeartRateBPM! - 140.0) < 0.01)
        #expect(abs(result.splits[4].averageInclinePercent! - 2.0) < 0.01)
        #expect(abs(result.splits[4].averageHeartRateBPM! - 160.0) < 0.01)
    }

    @Test func imperialSplitsIncludePartialFinalMile() throws {
        // 5000 m = 3 full miles (4828.032 m) + 171.968 m partial
        let session = treadmillRun(duration: 2000, speedAt: { _ in 2.5 })
        let result = try #require(SplitCalculator.compute(session: session, units: .imperial))
        #expect(result.splits.count == 4)
        #expect(!result.splits[0].isPartial)
        #expect(!result.splits[1].isPartial)
        #expect(!result.splits[2].isPartial)
        let last = result.splits[3]
        #expect(last.isPartial)
        #expect(abs(last.distanceMeters - (5000.0 - 3 * RunLabFormatting.metersPerMile)) < 0.01)
        #expect(abs(last.durationSeconds - (last.distanceMeters / 2.5)) < 0.05)
        #expect(abs(last.averageSpeedMetersPerSecond! - 2.5) < 0.001)
    }

    @Test func pauseInsideSplitIsExcludedFromActiveDurationAndFlagged() throws {
        // 0..300s @ 3.0 m/s = 900 m
        // 300..420s PAUSED (120s)
        // 420..720s @ 3.0 m/s = 900 m (total 1800 m)
        let pause = TimeIntervalWindow(
            start: baseDate.addingTimeInterval(300),
            end: baseDate.addingTimeInterval(420)
        )
        let session = treadmillRun(
            duration: 720,
            speedAt: { _ in 3.0 },
            hrAt: { t in (300..<420).contains(t) ? 95.0 : 155.0 },
            pauses: [pause]
        )
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 2)
        #expect(result.hasAnyPauses)
        #expect(!result.hasAnyGaps)

        let first = result.splits[0]
        #expect(!first.isPartial)
        #expect(first.hasPause)
        #expect(!first.hasGap)
        #expect(abs(first.pausedDurationSeconds - 120.0) < 0.1)
        #expect(abs(first.durationSeconds - (1000.0 / 3.0)) < 0.1)
        #expect(abs(first.endOffsetSeconds - (1000.0 / 3.0 + 120.0)) < 0.1)
        #expect(abs(first.averageSpeedMetersPerSecond! - 3.0) < 0.01)
        // Paused HR (95) must be excluded from split avg HR
        #expect(abs(first.averageHeartRateBPM! - 155.0) < 0.01)

        let second = result.splits[1]
        #expect(second.isPartial)
        #expect(!second.hasPause)
        #expect(abs(second.distanceMeters - 800.0) < 0.1)
        #expect(abs(second.durationSeconds - (800.0 / 3.0)) < 0.1)
    }

    @Test func interruptionGapIsSkippedWithoutFabricatingDistance() throws {
        // 0..200s @ 3.0 m/s = 600 m
        // 200..260s BLE interruption (60s) -> 0 m fabricated
        // 260..500s @ 3.0 m/s = 720 m (total 1320 m recorded)
        let gap = TimeIntervalWindow(
            start: baseDate.addingTimeInterval(200),
            end: baseDate.addingTimeInterval(260)
        )
        let session = treadmillRun(
            duration: 500,
            speedAt: { _ in 3.0 },
            interruptions: [gap]
        )
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.hasAnyGaps)
        #expect(result.isIncompleteCoverage)
        #expect(!result.hasAnyPauses)

        let first = result.splits[0]
        #expect(first.hasGap)
        #expect(!first.hasPause)
        #expect(first.gapDurationSeconds >= 59.0)
        #expect(abs(first.durationSeconds - (1000.0 / 3.0)) < 0.1)
        #expect(abs(first.averageSpeedMetersPerSecond! - 3.0) < 0.01)
        // Last pre-gap sample is at t=195 (dt=65s to t=260), so 195*3 + 240*3 = 1305m with nothing fabricated.
        #expect(abs(result.recordedDistanceMeters - 1305.0) < 0.01)
        #expect(result.note != nil)
    }

    @Test func manualConsoleWithoutTimeSeriesReturnsNil() {
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(1800),
            watchTotalDistanceMeters: 5000.0
        )
        let manual = TreadmillSessionRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(1800),
            captureMode: .manualConsole,
            manualEntry: ManualConsoleEntry(totalDistanceMeters: 5000.0),
            totalDistanceMeters: 5000.0,
            totalDistanceProvenance: .manualInput
        )
        let session = MatchedRunSession(healthKitWorkout: watch, treadmillSession: manual)
        #expect(SplitCalculator.compute(session: session, units: .metric) == nil)
        #expect(SplitCalculator.compute(session: session, units: .imperial) == nil)
    }

    @Test func manualConsoleWithWatchSamplesUsesWatchProvenance() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        var distSamples: [QuantityIntervalSample] = []
        for i in 0..<200 {
            let s = baseDate.addingTimeInterval(Double(i * 10))
            let e = baseDate.addingTimeInterval(Double((i + 1) * 10))
            distSamples.append(QuantityIntervalSample(start: s, end: e, value: 24.0, source: source))
        }
        // Watch recorded 4800m; manual console says 5000m
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(2000),
            watchTotalDistanceMeters: 4800.0,
            watchDistanceSamples: distSamples
        )
        let manual = TreadmillSessionRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(2000),
            captureMode: .manualConsole,
            manualEntry: ManualConsoleEntry(totalDistanceMeters: 5000.0),
            totalDistanceMeters: 5000.0,
            totalDistanceProvenance: .manualInput
        )
        let session = MatchedRunSession(healthKitWorkout: watch, treadmillSession: manual)
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.provenance == .watchMeasured)
        #expect(abs(result.recordedDistanceMeters - 4800.0) < 0.01)
        #expect(!result.isIncompleteCoverage)
        #expect(result.splits.count == 5)
        #expect(result.splits[4].isPartial)
        #expect(abs(result.splits[4].distanceMeters - 800.0) < 0.01)
        #expect(result.note != nil)
    }

    @Test func watchDistanceDeduplicatesSingleSourceAndHandlesOverlap() throws {
        let watchSrc = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        let phoneSrc = SampleSourceMetadata(sourceName: "iPhone", bundleIdentifier: "com.apple.health.phone", isWatch: false)
        var samples: [QuantityIntervalSample] = []
        for i in 0..<100 {
            let s = baseDate.addingTimeInterval(Double(i * 10))
            let e = baseDate.addingTimeInterval(Double((i + 1) * 10))
            samples.append(QuantityIntervalSample(start: s, end: e, value: 25.0, source: watchSrc))
            samples.append(QuantityIntervalSample(start: s, end: e, value: 30.0, source: phoneSrc))
        }
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(1000),
            source: watchSrc,
            watchTotalDistanceMeters: 2500.0,
            watchDistanceSamples: samples
        )
        let session = MatchedRunSession(healthKitWorkout: watch)
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(abs(result.recordedDistanceMeters - 2500.0) < 0.01)
        #expect(result.splits.count == 3)
        #expect(abs(result.splits[2].distanceMeters - 500.0) < 0.01)
    }

    @Test func missingInclineDoesNotFabricateZeroGrade() throws {
        let session = treadmillRun(duration: 800, speedAt: { _ in 2.5 }, gradeAt: { _ in nil })
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 2)
        #expect(result.splits.allSatisfy { $0.averageInclinePercent == nil })
    }

    @Test func nonDistanceAndPoolActivitiesReturnNil() {
        var strength = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(1800),
            watchTotalDistanceMeters: 500.0
        )
        strength.activity = .other("Strength Training")
        #expect(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: strength), units: .imperial) == nil)

        var swim = strength
        swim.activity = .swimming
        #expect(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: swim), units: .metric) == nil)
    }

    @Test func demoCohortThresholdAndDropoutRunsProduceHonestSplits() throws {
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: baseDate)
        let threshold = try #require(cohort.sessions.first { $0.title.contains("Threshold") })
        let tSplits = try #require(SplitCalculator.compute(session: threshold, units: .imperial))
        #expect(tSplits.splits.count >= 2)
        #expect(!tSplits.hasAnyGaps)

        let dropout = try #require(cohort.sessions.first { $0.title.contains("Dropout") })
        let dSplits = try #require(SplitCalculator.compute(session: dropout, units: .imperial))
        #expect(dSplits.hasAnyGaps)
        #expect(dSplits.isIncompleteCoverage)
        #expect(dSplits.splits.contains { $0.hasGap })

        let manual = try #require(cohort.sessions.first { $0.title.contains("Manual Console") })
        let mSplits = try #require(SplitCalculator.compute(session: manual, units: .metric))
        #expect(mSplits.provenance == .watchMeasured)
        #expect(mSplits.note != nil)

        let hills = try #require(cohort.sessions.first { $0.title.contains("Rolling Hills") })
        let hSplits = try #require(SplitCalculator.compute(session: hills, units: .metric))
        #expect(hSplits.splits.count == 6)
        #expect(hSplits.splits[5].isPartial)
        #expect(abs(hSplits.splits[5].distanceMeters - 20.0) < 0.5)
    }

    @Test func overlappingWatchDistanceSamplesDoNotDoubleCount() throws {
        let watchSrc = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        let samples = [
            QuantityIntervalSample(start: baseDate, end: baseDate.addingTimeInterval(200), value: 600, source: watchSrc),
            QuantityIntervalSample(start: baseDate.addingTimeInterval(100), end: baseDate.addingTimeInterval(300), value: 600, source: watchSrc),
            QuantityIntervalSample(start: baseDate.addingTimeInterval(300), end: baseDate.addingTimeInterval(500), value: 600, source: watchSrc)
        ]
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(500),
            source: watchSrc,
            watchTotalDistanceMeters: 1500,
            watchDistanceSamples: samples
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(abs(result.recordedDistanceMeters - 1500.0) < 0.01)
        #expect(result.splits.count == 2)
        #expect(abs(result.splits[1].distanceMeters - 500.0) < 0.01)
    }

    @Test func unpausedMissingSampleHoleIsFlaggedAsGap() throws {
        let session = treadmillRun(duration: 500, speedAt: { _ in 3.0 }, gapRange: 150..<190)
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.hasAnyGaps)
        #expect(!result.hasAnyPauses)
        #expect(result.splits[0].hasGap)
        #expect(result.splits[0].gapDurationSeconds >= 39.0)
        #expect(abs(result.splits[0].averageSpeedMetersPerSecond! - 3.0) < 0.01)
    }

    @Test func subTenMeterRemainderIsNotEmittedAsPartialSplit() throws {
        // 1005 m -> 1 full 1km split, 5 m remainder suppressed
        let session = treadmillRun(duration: 335, speedAt: { _ in 3.0 })
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 1)
        #expect(!result.splits[0].isPartial)
    }

    @Test func pauseExactlyAtSplitBoundaryDoesNotTagAdjacentSplits() throws {
        // 0..400s @ 2.5 m/s = 1000m, 400..460s PAUSED, 460..860s @ 2.5 m/s = 1000m
        let pause = TimeIntervalWindow(
            start: baseDate.addingTimeInterval(400),
            end: baseDate.addingTimeInterval(460)
        )
        let session = treadmillRun(duration: 860, speedAt: { _ in 2.5 }, pauses: [pause])
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 2)
        #expect(!result.splits[0].hasPause)
        #expect(!result.splits[1].hasPause)
        #expect(!result.hasAnyGaps)
        #expect(abs(result.splits[0].endOffsetSeconds - 400.0) < 0.01)
        #expect(abs(result.splits[1].startOffsetSeconds - 460.0) < 0.01)
    }

    @Test func watchRunningSpeedFallbackWorksWhenDistanceSamplesMissing() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        var speedSamples: [QuantityIntervalSample] = []
        for i in 0..<100 {
            let s = baseDate.addingTimeInterval(Double(i * 10))
            let e = baseDate.addingTimeInterval(Double((i + 1) * 10))
            speedSamples.append(QuantityIntervalSample(start: s, end: e, value: 3.0, source: source))
        }
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(1000),
            source: source,
            watchTotalDistanceMeters: 3000.0,
            watchRunningSpeedSamples: speedSamples
        )
        let session = MatchedRunSession(healthKitWorkout: watch)
        let result = try #require(SplitCalculator.compute(session: session, units: .metric))
        #expect(result.splits.count == 3)
        #expect(result.provenance == .watchMeasured)
        #expect(result.splits.allSatisfy { !$0.isPartial })
    }

    @Test func watchTwoSecondGapsDoNotWarnOrDropDuration() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        var distSamples: [QuantityIntervalSample] = []
        var hearts: [HeartRateSample] = []
        var cursor = 0.0
        var totalDistance = 0.0

        // 50 samples of 8s @ 26m each (= 1300m), separated by 2.0s–5.12s Watch pedometer gaps
        for i in 0..<50 {
            let s = baseDate.addingTimeInterval(cursor)
            let e = baseDate.addingTimeInterval(cursor + 8.0)
            distSamples.append(QuantityIntervalSample(start: s, end: e, value: 26.0, source: source))
            hearts.append(HeartRateSample(timestamp: baseDate.addingTimeInterval(cursor + 4.0), bpm: 150.0, source: source))
            totalDistance += 26.0
            let gap: TimeInterval = switch i {
            case 10: 2.56
            case 20: 5.12
            default: 2.0
            }
            if i == 10 {
                hearts.append(HeartRateSample(timestamp: baseDate.addingTimeInterval(cursor + 9.0), bpm: 170.0, source: source))
            }
            cursor += 8.0 + (i < 49 ? gap : 0.0)
        }

        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(cursor),
            source: source,
            watchTotalDistanceMeters: totalDistance,
            watchDistanceSamples: distSamples,
            heartRateSamples: hearts
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(result.provenance == .watchMeasured)
        #expect(!result.hasAnyGaps)
        #expect(!result.hasAnyPauses)
        #expect(!result.isIncompleteCoverage)
        #expect(result.note == nil)
        #expect(abs(result.recordedDistanceMeters - totalDistance) < 0.01)
        #expect(result.splits.count == 2)
        #expect(abs(result.splits[0].distanceMeters - 1000.0) < 0.01)
        #expect(abs(result.splits[1].distanceMeters - 300.0) < 0.01)
        #expect(abs(result.splits[0].endOffsetSeconds - result.splits[1].startOffsetSeconds) < 0.001)
        #expect(abs(result.splits[0].startOffsetSeconds - 0.0) < 0.001)
        #expect(abs(result.splits[1].endOffsetSeconds - cursor) < 0.001)
        for split in result.splits {
            #expect(!split.hasGap)
            #expect(split.gapDurationSeconds == 0)
            let spanElapsed = split.endOffsetSeconds - split.startOffsetSeconds
            #expect(abs(split.durationSeconds - spanElapsed) < 0.001)
            #expect(abs(split.averageSpeedMetersPerSecond! - (split.distanceMeters / split.durationSeconds)) < 0.001)
        }
        // HR inside the 2.4s inter-sample window at i==10 must be included (peak 170 bpm)
        #expect(result.splits[0].peakHeartRateBPM == 170.0)
    }

    @Test func watchRunningSpeedTwoSecondGapDoesNotWarnOrDropDuration() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        var speedSamples: [QuantityIntervalSample] = []
        var cursor = 0.0
        var totalDistance = 0.0
        for i in 0..<50 {
            let s = baseDate.addingTimeInterval(cursor)
            let e = baseDate.addingTimeInterval(cursor + 8.0)
            speedSamples.append(QuantityIntervalSample(start: s, end: e, value: 3.0, source: source))
            totalDistance += 24.0
            cursor += 8.0 + (i < 49 ? 2.0 : 0.0)
        }
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(cursor),
            source: source,
            watchTotalDistanceMeters: totalDistance,
            watchRunningSpeedSamples: speedSamples
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(!result.hasAnyGaps)
        #expect(!result.isIncompleteCoverage)
        #expect(abs(result.recordedDistanceMeters - totalDistance) < 0.01)
        for split in result.splits {
            #expect(abs(split.durationSeconds - (split.endOffsetSeconds - split.startOffsetSeconds)) < 0.001)
        }
        #expect(abs(result.splits[0].endOffsetSeconds - result.splits[1].startOffsetSeconds) < 0.001)
    }

    @Test func watchUnpausedStopCountsInSplitDurationLikeAppleFitness() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        // [0, 200] = 600m, unpaused 15s red-light stop [200, 215], [215, 415] = 600m
        let distSamples = [
            QuantityIntervalSample(start: baseDate, end: baseDate.addingTimeInterval(200), value: 600, source: source),
            QuantityIntervalSample(start: baseDate.addingTimeInterval(215), end: baseDate.addingTimeInterval(415), value: 600, source: source)
        ]
        let hearts = [
            HeartRateSample(timestamp: baseDate.addingTimeInterval(100), bpm: 160, source: source),
            HeartRateSample(timestamp: baseDate.addingTimeInterval(208), bpm: 140, source: source),
            HeartRateSample(timestamp: baseDate.addingTimeInterval(300), bpm: 165, source: source)
        ]
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(415),
            source: source,
            watchTotalDistanceMeters: 1200,
            watchDistanceSamples: distSamples,
            heartRateSamples: hearts
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(!result.hasAnyGaps)
        #expect(!result.hasAnyPauses)
        #expect(!result.isIncompleteCoverage)
        #expect(result.note == nil)
        #expect(abs(result.recordedDistanceMeters - 1200.0) < 0.01)

        let first = result.splits[0]
        let expectedDuration = (1000.0 / 3.0) + 15.0
        #expect(!first.hasGap)
        #expect(first.gapDurationSeconds == 0)
        #expect(abs(first.durationSeconds - expectedDuration) < 0.01)
        #expect(abs(first.endOffsetSeconds - expectedDuration) < 0.01)
        #expect(abs(first.averageSpeedMetersPerSecond! - (1000.0 / expectedDuration)) < 0.001)
        // Unpaused stop HR (140 bpm) stays included in active split HR
        #expect(abs(first.averageHeartRateBPM! - ((160.0 + 140.0 + 165.0) / 3.0)) < 0.01)
    }

    @Test func watchUnpausedStopAtSplitBoundaryCreditsNextSplit() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        // [0, 300] = 1000m (exact 1km), unpaused 20s stop [300, 320], [320, 620] = 1000m
        let distSamples = [
            QuantityIntervalSample(start: baseDate, end: baseDate.addingTimeInterval(300), value: 1000, source: source),
            QuantityIntervalSample(start: baseDate.addingTimeInterval(320), end: baseDate.addingTimeInterval(620), value: 1000, source: source)
        ]
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(620),
            source: source,
            watchTotalDistanceMeters: 2000,
            watchDistanceSamples: distSamples
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(result.splits.count == 2)
        #expect(!result.hasAnyGaps)
        #expect(abs(result.splits[0].durationSeconds - 300.0) < 0.01)
        #expect(abs(result.splits[1].startOffsetSeconds - 300.0) < 0.01)
        #expect(abs(result.splits[1].durationSeconds - 320.0) < 0.01)
    }

    @Test func watchPauseWithTwoSecondEdgeExcludesPauseAndKeepsUnpausedDuration() throws {
        let source = SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.watch", isWatch: true)
        // [0, 200] = 600m, pause [200, 260], 2s unpaused edge [260, 262], [262, 462] = 600m
        let pause = TimeIntervalWindow(
            start: baseDate.addingTimeInterval(200),
            end: baseDate.addingTimeInterval(260)
        )
        let distSamples = [
            QuantityIntervalSample(start: baseDate, end: baseDate.addingTimeInterval(200), value: 600, source: source),
            QuantityIntervalSample(start: baseDate.addingTimeInterval(262), end: baseDate.addingTimeInterval(462), value: 600, source: source)
        ]
        let hearts = [
            HeartRateSample(timestamp: baseDate.addingTimeInterval(100), bpm: 155.0, source: source),
            HeartRateSample(timestamp: baseDate.addingTimeInterval(230), bpm: 90.0, source: source),
            HeartRateSample(timestamp: baseDate.addingTimeInterval(261), bpm: 155.0, source: source),
            HeartRateSample(timestamp: baseDate.addingTimeInterval(320), bpm: 155.0, source: source)
        ]
        let watch = HealthKitWorkoutRecord(
            startDate: baseDate,
            endDate: baseDate.addingTimeInterval(462),
            source: source,
            pauseIntervals: [pause],
            watchTotalDistanceMeters: 1200,
            watchDistanceSamples: distSamples,
            heartRateSamples: hearts
        )
        let result = try #require(SplitCalculator.compute(session: MatchedRunSession(healthKitWorkout: watch), units: .metric))
        #expect(result.hasAnyPauses)
        #expect(!result.hasAnyGaps)
        #expect(!result.isIncompleteCoverage)

        let first = result.splits[0]
        #expect(first.hasPause)
        #expect(!first.hasGap)
        #expect(abs(first.pausedDurationSeconds - 60.0) < 0.001)
        let expectedActive = 200.0 + 2.0 + (400.0 / 3.0)
        #expect(abs(first.durationSeconds - expectedActive) < 0.01)
        #expect(abs(first.endOffsetSeconds - (expectedActive + 60.0)) < 0.01)
        // Paused HR (90 bpm) must be excluded
        #expect(abs(first.averageHeartRateBPM! - 155.0) < 0.01)
    }
}
