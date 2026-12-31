import Foundation
import Testing
@testable import RunLabCore

// MARK: - Shared Helpers

private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

private func makeStressTempDir(_ prefix: String = "runlab-stress") -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString.lowercased())", isDirectory: true)
}

private func assertOptionalFinite(_ value: Double?, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
    if let value {
        #expect(value.isFinite, "Expected \(label) to be finite, got \(value)", sourceLocation: sourceLocation)
    }
}

private func makeMatchedRun(
    id: UUID = UUID(),
    title: String = "Stress Run",
    notes: String? = nil,
    startDate: Date = Date(timeIntervalSince1970: 1_767_000_000),
    durationSeconds: Int = 1200,
    stepSeconds: Int = 5,
    speed: (Int) -> Double = { _ in 3.0 },
    grade: (Int) -> Double? = { _ in 0.0 },
    hr: (Int) -> Double? = { _ in 150.0 },
    watchPauses: [TimeIntervalWindow] = [],
    beltInterruptions: [TimeIntervalWindow] = [],
    droppedSampleRange: Range<Int>? = nil,
    watchDistanceScale: Double = 0.96,
    includeSteps: Bool = false
) -> MatchedRunSession {
    let endDate = startDate.addingTimeInterval(Double(durationSeconds))
    let source = SampleSourceMetadata(
        sourceName: "Apple Watch",
        bundleIdentifier: "com.apple.health.workout",
        deviceModel: "Watch",
        isWatch: true
    )

    var samples: [TreadmillSample] = []
    var hrSamples: [HeartRateSample] = []
    var stepSamples: [QuantityIntervalSample] = []
    var distance = 0.0

    for t in stride(from: 0, through: durationSeconds, by: stepSeconds) {
        let ts = startDate.addingTimeInterval(Double(t))
        let inDrop = droppedSampleRange?.contains(t) == true
        let inWatchPause = watchPauses.contains { ts >= $0.start && ts < $0.end }
        let inBeltPause = beltInterruptions.contains { ts >= $0.start && ts < $0.end }

        if !inDrop && !inBeltPause {
            samples.append(TreadmillSample(
                timestamp: ts,
                elapsedMonotonicSeconds: Double(t),
                speedMetersPerSecond: speed(t),
                inclinePercent: grade(t),
                cumulativeDistanceMeters: distance,
                qualityFlag: .good,
                distanceProvenance: .treadmillMeasured
            ))
        }
        if t < durationSeconds && !inDrop && !inBeltPause {
            let v = speed(t)
            if v.isFinite && v >= 0 {
                distance += v * Double(stepSeconds)
            }
        }
        if !inWatchPause, let bpm = hr(t) {
            hrSamples.append(HeartRateSample(timestamp: ts, bpm: bpm, source: source))
        }
        if includeSteps && t < durationSeconds && !inWatchPause && !inBeltPause {
            let stepEnd = startDate.addingTimeInterval(Double(min(durationSeconds, t + stepSeconds)))
            let steps = speed(t) > 0.5 ? 2.8 * Double(stepSeconds) : 0.0
            if steps > 0 {
                stepSamples.append(QuantityIntervalSample(start: ts, end: stepEnd, value: steps, source: source))
            }
        }
    }

    let watch = HealthKitWorkoutRecord(
        startDate: startDate,
        endDate: endDate,
        indoorClassification: .confirmedIndoor,
        source: source,
        pauseIntervals: watchPauses,
        watchTotalDistanceMeters: distance * watchDistanceScale,
        heartRateSamples: hrSamples,
        stepCountSamples: stepSamples,
        lastSyncedAt: endDate
    )
    let belt = TreadmillSessionRecord(
        startDate: startDate,
        endDate: endDate,
        captureMode: .ftmsLive,
        machineLabel: "Stress Treadmill",
        samples: samples,
        interruptionIntervals: beltInterruptions,
        totalDistanceMeters: distance,
        totalDistanceProvenance: .treadmillMeasured
    )
    return MatchedRunSession(
        id: id,
        title: title,
        notes: notes,
        healthKitWorkout: watch,
        treadmillSession: belt,
        isDemo: false,
        createdAt: startDate,
        updatedAt: endDate
    )
}

private actor StressMockHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable: Bool
    var authState: HealthAuthorizationState = .requested
    var delta: HealthSyncDelta = HealthSyncDelta()
    var refreshed: [HealthKitWorkoutRecord] = []

    init(available: Bool = true) {
        self.isHealthDataAvailable = available
    }

    func setDelta(_ delta: HealthSyncDelta, refreshed: [HealthKitWorkoutRecord] = []) {
        self.delta = delta
        self.refreshed = refreshed
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState { authState }
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta { delta }
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] {
        refreshed.filter { workoutIDs.contains($0.id) }
    }
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] {
        Array(delta.outdoorVO2MaxSamples.prefix(limit))
    }
}

private final class ControlledBLEClient: TreadmillBLEClientProtocol, @unchecked Sendable {
    private let stream: AsyncStream<BLEClientEvent>
    private let continuation: AsyncStream<BLEClientEvent>.Continuation

    init() {
        var captured: AsyncStream<BLEClientEvent>.Continuation!
        self.stream = AsyncStream { captured = $0 }
        self.continuation = captured
    }

    func emit(_ event: BLEClientEvent) { continuation.yield(event) }
    func events() -> AsyncStream<BLEClientEvent> { stream }
    func startScanning() async { continuation.yield(.stateChanged(.scanning)) }
    func stopScanning() async { continuation.yield(.stateChanged(.idle)) }
    func connect(to deviceID: UUID) async { continuation.yield(.stateChanged(.connected(deviceName: "Stress T6"))) }
    func disconnect() async { continuation.yield(.stateChanged(.disconnected(reason: nil))) }
}

private func waitUntil(
    timeoutMilliseconds: Int = 3000,
    condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
    while await !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

// MARK: - 1. FTMS Binary Fuzz & Edge-Case Suite

@Suite("FTMS Fuzz & Boundary Stress")
struct FTMSFuzzAndBoundaryTests {
    @Test("500 deterministic arbitrary payloads never crash and yield only finite fields")
    func seededBinaryFuzz500() {
        var rng = SplitMix64(seed: 0x5255_4e4c_4142_2026)
        var treadmillSuccesses = 0
        var featureSuccesses = 0
        var assembler = FTMSSessionAssembler()
        let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

        for i in 0..<500 {
            let length = Int(rng.next() % 65) // 0...64 inclusive
            var bytes = [UInt8]()
            bytes.reserveCapacity(length)
            for _ in 0..<length {
                bytes.append(UInt8(truncatingIfNeeded: rng.next()))
            }
            let payload = Data(bytes)

            if let packet = try? FTMSParser.parseTreadmillData(payload) {
                treadmillSuccesses += 1
                assertOptionalFinite(packet.speedMetersPerSecond, "speed[\(i)]")
                assertOptionalFinite(packet.averageSpeedMetersPerSecond, "avgSpeed[\(i)]")
                assertOptionalFinite(packet.totalDistanceMeters, "totalDistance[\(i)]")
                assertOptionalFinite(packet.inclinePercent, "incline[\(i)]")
                assertOptionalFinite(packet.rampAngleDegrees, "ramp[\(i)]")
                assertOptionalFinite(packet.positiveElevationGainMeters, "posGain[\(i)]")
                assertOptionalFinite(packet.negativeElevationGainMeters, "negGain[\(i)]")
                assertOptionalFinite(packet.instantaneousPaceKilometersPerMinute, "instPace[\(i)]")
                assertOptionalFinite(packet.averagePaceKilometersPerMinute, "avgPace[\(i)]")
                assertOptionalFinite(packet.totalEnergyKcal, "totalEnergy[\(i)]")
                assertOptionalFinite(packet.energyPerHourKcal, "energyPerHour[\(i)]")
                assertOptionalFinite(packet.energyPerMinuteKcal, "energyPerMinute[\(i)]")
                assertOptionalFinite(packet.heartRateBPM, "hr[\(i)]")
                assertOptionalFinite(packet.metabolicEquivalent, "met[\(i)]")
                assertOptionalFinite(packet.elapsedSeconds, "elapsed[\(i)]")
                assertOptionalFinite(packet.remainingSeconds, "remaining[\(i)]")
                assertOptionalFinite(packet.forceOnBeltNewtons, "force[\(i)]")
                assertOptionalFinite(packet.powerWatts, "power[\(i)]")
                #expect(!packet.summary.isEmpty)
            }

            if (try? FTMSParser.parseFeatureFlags(payload)) != nil {
                featureSuccesses += 1
            }

            _ = assembler.receive(
                payload,
                characteristicUUID: i.isMultiple(of: 7) ? FTMSConstants.featureUUID : FTMSConstants.treadmillDataUUID,
                receivedAt: baseDate.addingTimeInterval(Double(i)),
                monotonicSeconds: Double(i)
            )
        }

        #expect(treadmillSuccesses > 0)
        #expect(featureSuccesses > 0)
        let record = assembler.finalize(machineLabel: "Fuzz", featureFlags: nil, captureMode: .syntheticDemo)
        for sample in record.samples {
            assertOptionalFinite(sample.speedMetersPerSecond, "sample.speed")
            assertOptionalFinite(sample.cumulativeDistanceMeters, "sample.distance")
            assertOptionalFinite(sample.inclinePercent, "sample.incline")
        }
        assertOptionalFinite(record.totalDistanceMeters, "record.totalDistance")
    }

    @Test("Extreme valid FTMS values and unavailable sentinels decode accurately")
    func extremeBoundaryValuesAndSentinels() throws {
        // flags: speed present (bit 0 = 0), distance (bit 2), incline+ramp (bit 3) -> 0x000C
        // speed = 0xFFFF -> 65535/360 m/s = 655.35 km/h
        // distance = 0xFFFFFF -> 16,777,215 m
        // incline = 0x8000 -> -3276.8%
        // ramp = 0x8000 -> -3276.8 deg
        let extremes = Data([
            0x0C, 0x00,
            0xFF, 0xFF,
            0xFF, 0xFF, 0xFF,
            0x00, 0x80,
            0x00, 0x80
        ])
        let parsed = try FTMSParser.parseTreadmillData(extremes)
        let speed = try #require(parsed.speedMetersPerSecond)
        #expect(abs(speed - 65535.0 / 360.0) < 1e-12)
        #expect(abs(speed * 3.6 - 655.35) < 1e-9)
        #expect(parsed.totalDistanceMeters == 16_777_215.0)
        #expect(parsed.inclinePercent == -3276.8)
        #expect(parsed.rampAngleDegrees == -3276.8)

        // All sentinel "not available" values:
        // bit 0 = 1 (no speed), bit 3 (incline/ramp = 0x7FFF), bit 7 (energy = 0xFFFF, 0xFFFF, 0xFF),
        // bit 12 (force/power = 0x7FFF, 0x7FFF) -> flags = 0x1089
        let sentinels = Data([
            0x89, 0x10,
            0xFF, 0x7F, 0xFF, 0x7F,
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xFF, 0x7F, 0xFF, 0x7F
        ])
        let s = try FTMSParser.parseTreadmillData(sentinels)
        #expect(s.moreData)
        #expect(s.speedMetersPerSecond == nil)
        #expect(s.inclinePercent == nil)
        #expect(s.rampAngleDegrees == nil)
        #expect(s.totalEnergyKcal == nil)
        #expect(s.energyPerHourKcal == nil)
        #expect(s.energyPerMinuteKcal == nil)
        #expect(s.forceOnBeltNewtons == nil)
        #expect(s.powerWatts == nil)

        // Non-sentinel max energy values decode cleanly (0xFFFE, 0xFFFE, 0xFE)
        let maxEnergy = Data([
            0x81, 0x00,
            0xFE, 0xFF, 0xFE, 0xFF, 0xFE
        ])
        let e = try FTMSParser.parseTreadmillData(maxEnergy)
        #expect(e.totalEnergyKcal == 65534)
        #expect(e.energyPerHourKcal == 65534)
        #expect(e.energyPerMinuteKcal == 254)
    }

    @Test("Three back-to-back counter resets, zero-duration session, single-packet session, and bad timestamps")
    func counterResetsAndDegenerateSessions() throws {
        func makeDistanceFrame(speedRaw: UInt16 = 360, distance: UInt32) -> Data {
            Data([
                0x04, 0x00,
                UInt8(speedRaw & 0xFF), UInt8((speedRaw >> 8) & 0xFF),
                UInt8(distance & 0xFF), UInt8((distance >> 8) & 0xFF), UInt8((distance >> 16) & 0xFF)
            ])
        }

        // 3 distinct counter resets: 100->10, 50->5, 40->2->22
        let distances: [UInt32] = [100, 10, 50, 5, 40, 2, 22]
        let base = Date(timeIntervalSince1970: 1_767_000_000)
        var assembler = FTMSSessionAssembler()
        for (idx, d) in distances.enumerated() {
            let p = try FTMSParser.parseTreadmillData(makeDistanceFrame(distance: d))
            assembler.consume(p, receivedAt: base.addingTimeInterval(Double(idx)), monotonicSeconds: Double(idx))
        }
        let multiReset = assembler.finalize(machineLabel: "ResetTest", featureFlags: nil, captureMode: .ftmsLive)
        #expect(multiReset.counterResetTimestamps.count == 3)
        #expect(multiReset.totalDistanceMeters == 212.0)
        #expect(multiReset.totalDistanceProvenance == .treadmillMeasured)
        let cumulative = multiReset.samples.compactMap(\.cumulativeDistanceMeters)
        #expect(cumulative == cumulative.sorted())
        #expect(multiReset.parserWarnings.count == 3)

        // Zero-duration session (two frames at exact same timestamp)
        var zeroDur = FTMSSessionAssembler()
        let f1 = try FTMSParser.parseTreadmillData(makeDistanceFrame(distance: 0))
        let f2 = try FTMSParser.parseTreadmillData(makeDistanceFrame(distance: 0))
        zeroDur.consume(f1, receivedAt: base, monotonicSeconds: 0)
        zeroDur.consume(f2, receivedAt: base, monotonicSeconds: 0)
        let zeroRecord = zeroDur.finalize(machineLabel: "ZeroDur", featureFlags: nil, captureMode: .ftmsLive)
        #expect(zeroRecord.startDate == zeroRecord.endDate)
        #expect(zeroRecord.window.duration == 0)
        #expect(zeroRecord.totalDistanceMeters == 0)

        // Single-packet session
        var single = FTMSSessionAssembler()
        single.consume(try FTMSParser.parseTreadmillData(makeDistanceFrame(distance: 42)), receivedAt: base, monotonicSeconds: 10)
        let singleRecord = single.finalize(machineLabel: "Single", featureFlags: nil, captureMode: .ftmsLive)
        #expect(singleRecord.samples.count == 1)
        #expect(singleRecord.window.duration == 0)
        #expect(singleRecord.totalDistanceMeters == 42)

        // Out-of-order and non-finite monotonic timestamps are rejected cleanly
        var badTS = FTMSSessionAssembler()
        badTS.consume(f1, receivedAt: base, monotonicSeconds: 10)
        #expect(badTS.consume(f2, receivedAt: base.addingTimeInterval(1), monotonicSeconds: 9) == nil)
        #expect(badTS.consume(f2, receivedAt: base.addingTimeInterval(2), monotonicSeconds: .nan) == nil)
        #expect(badTS.consume(f2, receivedAt: base.addingTimeInterval(3), monotonicSeconds: .infinity) == nil)
        #expect(badTS.consume(f2, receivedAt: base.addingTimeInterval(4), monotonicSeconds: -.infinity) == nil)
        #expect(badTS.parserWarnings.count == 4)
    }
}

// MARK: - 2. Long-Duration 3-Hour Stress & Performance Test

@Suite("3-Hour Long-Duration Stress")
struct LongDurationStressTests {
    @Test("Realistic 3-hour matched run analyzes and exports cleanly with finite outputs and strict CSV widths")
    func threeHourEndToEndStress() {
        let start = Date(timeIntervalSince1970: 1_767_000_000)
        let duration = 10_800 // 3 hours
        let pause1 = TimeIntervalWindow(start: start.addingTimeInterval(1800), end: start.addingTimeInterval(1860))
        let pause2 = TimeIntervalWindow(start: start.addingTimeInterval(5400), end: start.addingTimeInterval(5460))
        let dropoutStart = 7200
        let dropoutEnd = 7245
        let dropoutWindow = TimeIntervalWindow(
            start: start.addingTimeInterval(Double(dropoutStart)),
            end: start.addingTimeInterval(Double(dropoutEnd))
        )

        let session = makeMatchedRun(
            title: "3-Hour Ultra Prep",
            startDate: start,
            durationSeconds: duration,
            stepSeconds: 5,
            speed: { t in
                // Include two interval surges early so IntervalDetector has work periods too
                if (600..<720).contains(t) || (900..<1020).contains(t) { return 3.6 }
                return 2.7 + 0.15 * sin(Double(t) / 900.0)
            },
            grade: { t in
                let cycle = (t / 600) % 4
                return [0.0, 2.0, 4.5, 1.0][cycle]
            },
            hr: { t in
                if (600..<720).contains(t) || (900..<1020).contains(t) { return 172 }
                return 142.0 + Double(t) / 10_800.0 * 14.0 + 3.0 * sin(Double(t) / 300.0)
            },
            watchPauses: [pause1, pause2],
            beltInterruptions: [dropoutWindow],
            droppedSampleRange: dropoutStart..<dropoutEnd,
            includeSteps: true
        )

        let profile = UserPhysiologyProfile(ageYears: 24, customMaxHeartRateBPM: 196)
        let clock = ContinuousClock()
        let begin = clock.now

        let snapshot = WorkoutAnalyzer.analyze(session: session, profile: profile)
        let flat = FlatEquivalentPaceEngine.evaluate(session: session)
        let drift = CardiacDriftAnalyzer.analyze(session: session)
        let intervals = IntervalDetector.detect(session: session)
        let stats = RecordsAndStatsEngine.summarize(sessions: [session], referenceDate: start.addingTimeInterval(Double(duration)))
        let exporter = CSVExporter()
        let csv = exporter.exportSessionCSV(session, analysis: snapshot)
        let rows = exporter.parseCSV(csv)

        let elapsed = clock.now - begin
        #expect(elapsed < .seconds(15), "3-hour analysis + CSV export took too long: \(elapsed)")

        // Synchronized trace should cover every second of the 3-hour window
        #expect(snapshot.synchronizedTrace.count == duration)
        // Pauses and BLE dropout must be flagged as gaps
        #expect(snapshot.synchronizedTrace[1830].isGap)
        #expect(snapshot.synchronizedTrace[5430].isGap)
        #expect(snapshot.synchronizedTrace[7220].isGap)
        #expect(!snapshot.synchronizedTrace[100].isGap)

        for point in snapshot.synchronizedTrace {
            assertOptionalFinite(point.heartRateBPM, "trace.hr")
            assertOptionalFinite(point.speedMetersPerSecond, "trace.speed")
            assertOptionalFinite(point.inclinePercent, "trace.incline")
            assertOptionalFinite(point.estimatedVO2MLKgMin, "trace.vo2")
        }

        // Core analytics checks
        assertOptionalFinite(snapshot.averageHeartRateBPM, "avgHR")
        assertOptionalFinite(snapshot.peakHeartRateBPM, "peakHR")
        assertOptionalFinite(snapshot.averageSpeedMetersPerSecond, "avgSpeed")
        assertOptionalFinite(snapshot.averageInclinePercent, "avgIncline")
        #expect(snapshot.heartRateCoverageRatio.isFinite)

        if let f = flat.value {
            #expect(f.actualDistanceMeters.isFinite && f.actualDistanceMeters > 25_000)
            #expect(f.estimatedFlatDurationSeconds.isFinite)
            #expect(f.equivalentFlatSpeedMetersPerSecond.isFinite)
            #expect(f.equivalentElevationGainMeters.isFinite && f.equivalentElevationGainMeters > 0)
        } else {
            Issue.record("Expected flat-equivalent estimate to be available for 3-hour run with full incline")
        }
        if let d = drift.value {
            #expect(d.driftPercent.isFinite)
        }
        #expect(intervals.isAvailable)
        if let iv = intervals.value {
            #expect(iv.intervals.count >= 2)
            #expect(iv.baselineSpeedMetersPerSecond.isFinite)
        }

        #expect(stats.totalRuns == 1)
        #expect(stats.totalDistanceMeters.isFinite && stats.totalDistanceMeters > 25_000)
        #expect(stats.totalActiveDurationSeconds.isFinite)
        #expect(!stats.personalRecords.isEmpty)

        // Strict RFC 4180 CSV verification
        #expect(rows.count > 6000)
        #expect(rows[0] == CSVExporter.columns)
        let forbidden = Set(["nan", "inf", "-inf", "null"])
        for row in rows {
            #expect(row.count == 10)
            #expect(!forbidden.contains(row[6].lowercased()))
        }
    }
}

// MARK: - 3. Adversarial & Boundary Physiology Tests

@Suite("Adversarial Physiology Boundaries")
struct AdversarialPhysiologyTests {
    private let base = Date(timeIntervalSince1970: 1_767_000_000)
    private let profile = UserPhysiologyProfile(customMaxHeartRateBPM: 200)

    private func makeStages(_ hrs: [Double], speeds: [Double]? = nil, inclines: [Double]? = nil) -> [VO2MaxStagePoint] {
        let id = UUID()
        return hrs.enumerated().map { idx, hr in
            VO2MaxStagePoint(
                sessionID: id,
                speedKmh: speeds?[idx] ?? (9.0 + Double(idx)),
                inclinePercent: inclines?[idx] ?? 0.0,
                meanHeartRateBPM: hr,
                estimatedVO2MLKgMin: -1,
                durationSeconds: 180
            )
        }
    }

    @Test("NaN, +/-Inf, negative speeds/distances, zero duration, and reversed dates across all 12 analyzers")
    func adversarialInputsAcrossEveryAnalyzer() {
        let badScalars: [Double] = [.nan, .infinity, -.infinity, -5.0, -0.01, 0.0]

        // 1. ACSMMetabolicModel
        for s in badScalars {
            for g in [Double?.none] + badScalars.map({ Optional($0) }) {
                let res = ACSMMetabolicModel.runningVO2(speedMetersPerSecond: s, inclinePercent: g)
                assertOptionalFinite(res, "ACSM(\(s), \(String(describing: g)))")
                #expect(res == nil)
            }
        }

        // 2. FlatEquivalentPaceEngine.costRatio
        for g in badScalars {
            let ratio = FlatEquivalentPaceEngine.costRatio(inclinePercent: g)
            #expect(ratio.isFinite && ratio >= 0.70, "costRatio(\(g)) was \(ratio)")
        }

        // Build adversarial MatchedRunSessions
        let reversedStart = base.addingTimeInterval(1800)
        let reversedEnd = base
        let reversedWatch = HealthKitWorkoutRecord(
            startDate: reversedStart,
            endDate: reversedEnd,
            activeDurationSeconds: -1800,
            watchTotalDistanceMeters: -5000,
            heartRateSamples: [HeartRateSample(timestamp: base, bpm: .nan)]
        )
        let reversedBelt = TreadmillSessionRecord(
            startDate: reversedStart,
            endDate: reversedEnd,
            captureMode: .ftmsLive,
            samples: [
                TreadmillSample(timestamp: reversedStart, elapsedMonotonicSeconds: 0, speedMetersPerSecond: -3, inclinePercent: .nan, cumulativeDistanceMeters: -100),
                TreadmillSample(timestamp: reversedEnd, elapsedMonotonicSeconds: -1800, speedMetersPerSecond: .infinity, inclinePercent: -.infinity, cumulativeDistanceMeters: .nan)
            ],
            totalDistanceMeters: -5000
        )

        var badSessions: [MatchedRunSession] = [
            MatchedRunSession(title: "Reversed", healthKitWorkout: reversedWatch, treadmillSession: reversedBelt)
        ]

        for scalar in [.nan, .infinity, -.infinity, -3.0] {
            badSessions.append(makeMatchedRun(
                title: "Scalar \(scalar)",
                startDate: base,
                durationSeconds: 1200,
                speed: { _ in scalar },
                grade: { _ in scalar },
                hr: { _ in scalar },
                watchDistanceScale: scalar,
                includeSteps: true
            ))
        }

        // Zero-duration session
        badSessions.append(makeMatchedRun(
            title: "Zero Duration",
            startDate: base,
            durationSeconds: 0,
            speed: { _ in 3.0 },
            grade: { _ in 1.0 },
            hr: { _ in 150.0 },
            includeSteps: true
        ))

        // Negative watch/treadmill totals with normal timestamps
        var negDistSession = makeMatchedRun(title: "Negative Totals", startDate: base, durationSeconds: 1200)
        negDistSession.healthKitWorkout?.watchTotalDistanceMeters = -4000
        negDistSession.treadmillSession?.totalDistanceMeters = -4200
        badSessions.append(negDistSession)

        for session in badSessions {
            // 3. VO2MaxEstimator
            let vo2 = VO2MaxEstimator.estimate(session: session, profile: profile)
            if let v = vo2.value {
                #expect(v.vo2MaxMLKgMin.isFinite && v.standardErrorMLKgMin.isFinite)
            }
            let vo2Long = VO2MaxEstimator.estimateLongitudinal(sessions: [session], profile: profile, referenceDate: base.addingTimeInterval(3600))
            if let v = vo2Long.value {
                #expect(v.vo2MaxMLKgMin.isFinite)
            }

            // 4. FlatEquivalentPaceEngine
            let flat = FlatEquivalentPaceEngine.evaluate(session: session)
            if let v = flat.value {
                #expect(v.actualDistanceMeters.isFinite && v.estimatedFlatDurationSeconds.isFinite && v.equivalentFlatSpeedMetersPerSecond.isFinite)
            }

            // 5. RaceTimePredictor
            let race = RaceTimePredictor.predict(sessions: [session], profile: profile, referenceDate: base.addingTimeInterval(3600))
            if let v = race.value {
                #expect(v.predictions.allSatisfy { $0.predictedSeconds.isFinite && $0.optimisticSeconds.isFinite && $0.conservativeSeconds.isFinite })
            }

            // 6. CardiacDriftAnalyzer
            let drift = CardiacDriftAnalyzer.analyze(session: session)
            if let v = drift.value {
                #expect(v.driftPercent.isFinite && v.earlyHalfMeanHRBPM.isFinite && v.lateHalfMeanHRBPM.isFinite)
            }

            // 7. EfficiencyAnalyzer
            let eff = EfficiencyAnalyzer.analyze(session: session)
            if let v = eff.value {
                #expect(v.metersPerBeat.isFinite && v.meanSpeedMetersPerMinute.isFinite && v.meanHeartRateBPM.isFinite)
            }

            // 8. BiomechanicsAnalyzer
            let bio = BiomechanicsAnalyzer.analyze(session: session)
            if let v = bio.value {
                #expect(v.cadenceStepsPerMinute.isFinite && v.totalSteps.isFinite)
                assertOptionalFinite(v.averageStepLengthMeters, "bio.stepLength")
            }

            // 9. IntervalDetector
            let iv = IntervalDetector.detect(session: session)
            if let v = iv.value {
                #expect(v.baselineSpeedMetersPerSecond.isFinite)
                #expect(v.intervals.allSatisfy { $0.durationSeconds.isFinite && $0.distanceMeters.isFinite && $0.meanSpeedMetersPerSecond.isFinite })
            }

            // 10. LactateThresholdEstimator
            let lt = LactateThresholdEstimator.estimate(session: session)
            if let v = lt.value {
                #expect(v.thresholdSpeedMetersPerSecond.isFinite && v.thresholdHeartRateBPM.isFinite && v.deflectionConfidence.isFinite)
            }

            // 11. DeviceAgreementAnalyzer
            let da = DeviceAgreementAnalyzer.analyze(session: session)
            if let v = da.value {
                #expect(v.signedDisagreementPercent.isFinite && v.absoluteDisagreementPercent.isFinite && v.treadmillDistanceMeters > 0)
            }

            // 12. RecordsAndStatsEngine
            let stats = RecordsAndStatsEngine.summarize(sessions: [session], referenceDate: base.addingTimeInterval(3600))
            #expect(stats.totalDistanceMeters.isFinite && stats.totalActiveDurationSeconds.isFinite)
            #expect(stats.personalRecords.allSatisfy { $0.value.isFinite && $0.value > 0 })

            // 13. WorkoutAnalyzer (aggregate)
            let snap = WorkoutAnalyzer.analyze(session: session, profile: profile)
            assertOptionalFinite(snap.averageHeartRateBPM, "snap.avgHR")
            assertOptionalFinite(snap.peakHeartRateBPM, "snap.peakHR")
            assertOptionalFinite(snap.averageSpeedMetersPerSecond, "snap.avgSpeed")
            assertOptionalFinite(snap.averageInclinePercent, "snap.avgIncline")
            #expect(snap.heartRateCoverageRatio.isFinite)
        }

        // Also feed NaN / Inf directly into stage-based estimators
        for badHR in [Double.nan, .infinity, -.infinity, 0, -120] {
            let ptsWithFourValid = makeStages([badHR, 130, 140, 150, 160])
            let vo2 = VO2MaxEstimator.estimateFromStages(ptsWithFourValid, profile: profile)
            if let v = vo2.value {
                #expect(v.vo2MaxMLKgMin.isFinite && v.standardErrorMLKgMin.isFinite)
                #expect(v.stages.allSatisfy { $0.meanHeartRateBPM.isFinite && $0.meanHeartRateBPM >= 110 })
            }
            let ptsWithTwoValid = makeStages([badHR, 130, 160])
            #expect(!VO2MaxEstimator.estimateFromStages(ptsWithTwoValid, profile: profile).isAvailable)
            #expect(!LactateThresholdEstimator.estimateFromStages(ptsWithFourValid).isAvailable)
        }
        for badSpeed in [Double.nan, .infinity, -.infinity, -5, 0] {
            let ptsWithFourValid = makeStages([120, 130, 140, 150, 160], speeds: [badSpeed, 10, 11, 12, 13])
            let vo2 = VO2MaxEstimator.estimateFromStages(ptsWithFourValid, profile: profile)
            if let v = vo2.value {
                #expect(v.vo2MaxMLKgMin.isFinite && v.standardErrorMLKgMin.isFinite)
                #expect(v.stages.allSatisfy { $0.speedKmh.isFinite && $0.speedKmh > 8.04 })
            }
            let ptsWithTwoValid = makeStages([120, 130, 160], speeds: [badSpeed, 10, 13])
            #expect(!VO2MaxEstimator.estimateFromStages(ptsWithTwoValid, profile: profile).isAvailable)
            #expect(!LactateThresholdEstimator.estimateFromStages(ptsWithFourValid).isAvailable)
        }
    }

    @Test("Age (9,10,17,18,95,96,nil) and custom HRmax (129,130,230,231,NaN,Inf) boundaries")
    func profileHeartRateBoundaries() {
        #expect(UserPhysiologyProfile(ageYears: 9).resolvedMaxHeartRate() == nil)
        let age10 = UserPhysiologyProfile(ageYears: 10).resolvedMaxHeartRate()
        #expect(age10?.bpm == 201.0)
        #expect(age10?.isTeen == true)

        let age17 = UserPhysiologyProfile(ageYears: 17).resolvedMaxHeartRate()
        #expect(age17?.bpm == 208.0 - 0.7 * 17)
        #expect(age17?.isTeen == true)

        let age18 = UserPhysiologyProfile(ageYears: 18).resolvedMaxHeartRate()
        #expect(age18?.bpm == 208.0 - 0.7 * 18)
        #expect(age18?.isTeen == false)

        let age95 = UserPhysiologyProfile(ageYears: 95).resolvedMaxHeartRate()
        #expect(age95?.bpm == 208.0 - 0.7 * 95)
        #expect(age95?.isTeen == false)

        #expect(UserPhysiologyProfile(ageYears: 96).resolvedMaxHeartRate() == nil)
        #expect(UserPhysiologyProfile(ageYears: nil).resolvedMaxHeartRate() == nil)

        // Custom HRmax boundaries
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: 129).resolvedMaxHeartRate() == nil)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: 130).resolvedMaxHeartRate()?.bpm == 130)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: 230).resolvedMaxHeartRate()?.bpm == 230)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: 231).resolvedMaxHeartRate() == nil)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: .nan).resolvedMaxHeartRate() == nil)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: .infinity).resolvedMaxHeartRate() == nil)
        #expect(UserPhysiologyProfile(customMaxHeartRateBPM: -.infinity).resolvedMaxHeartRate() == nil)

        // Out-of-range custom HRmax falls back to valid age if provided
        let fallback = UserPhysiologyProfile(ageYears: 20, customMaxHeartRateBPM: 250).resolvedMaxHeartRate()
        #expect(fallback?.bpm == 194.0)
    }

    @Test("Exact 28-day VO2 pooling boundary and exact 56-day race prediction boundary")
    func exactDayWindowBoundaries() {
        // 3-stage progression session suitable for VO2MaxEstimator
        let vo2Session = makeMatchedRun(
            startDate: base,
            durationSeconds: 450,
            speed: { 2.5 + Double($0 / 150) * 0.5 },
            grade: { _ in 0 },
            hr: { $0 % 150 < 60 ? 100 : 120 + Double($0 / 150) * 15 }
        )

        #expect(VO2MaxEstimator.estimateLongitudinal(
            sessions: [vo2Session],
            profile: profile,
            windowDays: 28,
            referenceDate: base.addingTimeInterval(28 * 86_400)
        ).isAvailable)
        #expect(!VO2MaxEstimator.estimateLongitudinal(
            sessions: [vo2Session],
            profile: profile,
            windowDays: 28,
            referenceDate: base.addingTimeInterval(28 * 86_400 + 1)
        ).isAvailable)
        #expect(!VO2MaxEstimator.estimateLongitudinal(
            sessions: [vo2Session],
            profile: profile,
            windowDays: 28,
            referenceDate: base.addingTimeInterval(-1)
        ).isAvailable)

        // Sustained 12-min effort suitable for RaceTimePredictor
        let raceSession = makeMatchedRun(
            startDate: base,
            durationSeconds: 720,
            speed: { _ in 3.2 },
            grade: { _ in 0 },
            hr: { _ in 180 }
        )

        #expect(RaceTimePredictor.predict(
            sessions: [raceSession],
            profile: profile,
            referenceDate: base.addingTimeInterval(56 * 86_400)
        ).isAvailable)
        #expect(!RaceTimePredictor.predict(
            sessions: [raceSession],
            profile: profile,
            referenceDate: base.addingTimeInterval(56 * 86_400 + 1)
        ).isAvailable)
        #expect(!RaceTimePredictor.predict(
            sessions: [raceSession],
            profile: profile,
            referenceDate: base.addingTimeInterval(-1)
        ).isAvailable)
    }

    @Test("Identical-HR stages (Sxx == 0) withhold cleanly even with minHRSpanBPM == 0")
    func zeroVarianceHeartRateWithholds() {
        let identical = makeStages([140, 140, 140, 140])
        let defaultSpan = VO2MaxEstimator.estimateFromStages(identical, profile: profile)
        #expect(!defaultSpan.isAvailable)

        let zeroSpan = VO2MaxEstimator.estimateFromStages(identical, profile: profile, minHRSpanBPM: 0)
        #expect(!zeroSpan.isAvailable)
    }

    @Test("Non-deflecting linear ramp and upward-curving ramp withhold lactate threshold cleanly")
    func lactateThresholdLinearAndUpwardRampsWithhold() {
        // Perfectly linear HR-speed ramp
        let linear = makeStages([120, 130, 140, 150, 160, 170], speeds: [9, 10, 11, 12, 13, 14])
        #expect(!LactateThresholdEstimator.estimateFromStages(linear).isAvailable)

        // Upward-curving (accelerating slope) HR-speed ramp
        let upward = makeStages([120, 124, 130, 138, 150, 166], speeds: [9, 10, 11, 12, 13, 14])
        #expect(!LactateThresholdEstimator.estimateFromStages(upward).isAvailable)

        // Flat / zero-variance HR across speeds
        let flatHR = makeStages([140, 140, 140, 140, 140], speeds: [9, 10, 11, 12, 13])
        #expect(!LactateThresholdEstimator.estimateFromStages(flatHR).isAvailable)
    }
}

// MARK: - 4. Concurrent Storage & Persistence Stress Suite

@Suite("Concurrent Storage & CSV Stress")
struct ConcurrentStorageStressTests {
    @Test("30 concurrent mixed LocalSessionStore operations complete race-free with backup exclusion")
    func concurrentActorOperations30() async throws {
        let root = makeStressTempDir("runlab-concurrent")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)
        let base = Date(timeIntervalSince1970: 1_767_000_000)

        // Pre-seed 5 sessions earmarked for concurrent deletion
        var deleteIDs: [UUID] = []
        for i in 0..<5 {
            let id = UUID()
            deleteIDs.append(id)
            try await store.saveSession(makeMatchedRun(
                id: id,
                title: "DeleteMe \(i)",
                startDate: base.addingTimeInterval(Double(-i * 3600)),
                durationSeconds: 300
            ))
        }

        // Launch 30 concurrent operations:
        // 10 saves + 5 deletes + 5 loads + 5 pref writes + 5 outdoor VO2 writes = 30
        let savedIDs: [UUID] = (0..<10).map { _ in UUID() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<10 {
                let id = savedIDs[i]
                group.addTask {
                    try await store.saveSession(makeMatchedRun(
                        id: id,
                        title: "Concurrent Run \(i)",
                        startDate: base.addingTimeInterval(Double(i * 600)),
                        durationSeconds: 300
                    ))
                }
            }
            for id in deleteIDs {
                group.addTask {
                    try await store.deleteSession(id: id)
                }
            }
            for _ in 0..<5 {
                group.addTask {
                    _ = try await store.loadAllSessions()
                }
            }
            for i in 0..<5 {
                group.addTask {
                    try await store.savePreferences(AppPreferences(
                        units: i.isMultiple(of: 2) ? .metric : .imperial,
                        appearance: .dark,
                        isDemoModeEnabled: false,
                        profile: UserPhysiologyProfile(ageYears: 18 + i)
                    ))
                }
            }
            for i in 0..<5 {
                group.addTask {
                    let samples = [
                        OutdoorVO2MaxSample(
                            date: base.addingTimeInterval(Double(i * 86_400)),
                            vo2MaxMLKgMin: 48.0 + Double(i) * 0.5
                        )
                    ]
                    try await store.saveOutdoorVO2Samples(samples)
                }
            }
            try await group.waitForAll()
        }

        let loaded = try await store.loadAllSessions()
        #expect(loaded.count == 10)
        #expect(Set(loaded.map(\.id)) == Set(savedIDs))
        #expect(await store.lastLoadWarnings.isEmpty)

        let summary = await store.storageSummary()
        #expect(summary.sessionCount == 10)
        #expect(summary.quarantineCount == 0)
        #expect(summary.excludedFromBackup == true)

        // Ensure preferences and outdoor VO2 files remain valid JSON
        let prefs = try await store.loadPreferences()
        #expect(prefs.profile.ageYears != nil)
        let vo2 = try await store.loadOutdoorVO2Samples()
        #expect(vo2.count == 1)
    }

    @Test("Unicode titles and quoted/comma/newline notes round-trip in store while CSV stays RFC 4180 clean and private")
    func unicodePersistenceAndLongitudinalCSV10() async throws {
        let root = makeStressTempDir("runlab-unicode")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)
        let base = Date(timeIntervalSince1970: 1_767_000_000)

        let unicodeTitle = "🏃‍♂️ Morning Tempo — Café 大阪 #1"
        let trickyNotes = "Felt \"strong\", steady cadence.\r\nSplit: 4:05/km, HR=162\nNext: cooldown!"

        let primary = makeMatchedRun(
            title: unicodeTitle,
            notes: trickyNotes,
            startDate: base,
            durationSeconds: 900
        )
        try await store.saveSession(primary)

        let reloaded = try await store.loadAllSessions()
        #expect(reloaded.count == 1)
        #expect(reloaded[0].title == unicodeTitle)
        #expect(reloaded[0].notes == trickyNotes)

        // CSVExporter must exclude PII/notes, and parseCSV must round-trip RFC 4180 special fields
        let exporter = CSVExporter()
        let singleCSV = exporter.exportSessionCSV(primary, analysis: WorkoutAnalyzer.analyze(session: primary))
        #expect(!singleCSV.contains("Café"))
        #expect(!singleCSV.contains("Felt"))
        #expect(exporter.parseCSV(singleCSV).allSatisfy { $0.count == 10 })

        let rfcMatrix: [[String]] = [
            ["header_1", "header_2", "header_3"],
            [unicodeTitle, trickyNotes, "plain, \"quoted\""],
            ["", "lineA\nlineB", "日本語テスト"]
        ]
        let serialized = rfcMatrix.map { row in
            row.map { field -> String in
                if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
                    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return field
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
        #expect(exporter.parseCSV(serialized) == rfcMatrix)

        // Large 10-session longitudinal export
        var sessions: [MatchedRunSession] = []
        var analyses: [UUID: WorkoutAnalysisSnapshot] = [:]
        for i in 0..<10 {
            let s = makeMatchedRun(
                title: "Longitudinal Run \(i)",
                startDate: base.addingTimeInterval(Double(i * 86_400)),
                durationSeconds: 1200,
                speed: { _ in 2.6 + Double(i) * 0.08 },
                grade: { _ in Double(i % 4) },
                hr: { _ in 145 + Double(i) }
            )
            sessions.append(s)
            analyses[s.id] = WorkoutAnalyzer.analyze(session: s, profile: UserPhysiologyProfile(ageYears: 22))
        }

        let summaryCSV = exporter.exportLongitudinalSummaryCSV(sessions: sessions, analyses: analyses)
        let rows = exporter.parseCSV(summaryCSV)
        #expect(rows[0] == CSVExporter.columns)
        #expect(rows.count > 100)
        #expect(rows.allSatisfy { $0.count == 10 })
        // First data row belongs to newest session (i == 9)
        #expect(rows[1][0] == sessions[9].id.uuidString.lowercased())
    }
}

// MARK: - 5. ViewModel & Workflow Edge-Case Stress Suite

@Suite("ViewModel Workflow Edge Cases")
struct ViewModelStressTests {
    private let fixedNow = Date(timeIntervalSince1970: 1_767_000_000)

    @MainActor
    @Test("Rapid demo mode toggles and resets preserve real sessions intact and never write demo sessions to disk")
    func rapidDemoModeTogglingPreservesRealData() async throws {
        let dir = makeStressTempDir("runlab-demo-toggle")
        defer { try? FileManager.default.removeItem(at: dir) }
        let localStore = LocalSessionStore(rootDirectory: dir)
        let health = StressMockHealthService()

        let real1 = makeMatchedRun(title: "Real Run 1", startDate: fixedNow.addingTimeInterval(-7200), durationSeconds: 1200)
        let real2 = makeMatchedRun(title: "Real Run 2", startDate: fixedNow.addingTimeInterval(-3600), durationSeconds: 1800)
        try await localStore.saveSession(real1)
        try await localStore.saveSession(real2)

        let appStore = RunLabAppStore(store: localStore, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await appStore.bootstrap()
        #expect(appStore.realSessions.count == 2)

        for _ in 0..<5 {
            await appStore.toggleDemoMode(true)
            #expect(appStore.isDemoMode)
            #expect(appStore.activeSessions.count == 18)
            #expect(appStore.activeSessions.allSatisfy { $0.isDemo })

            appStore.resetDemoData()
            #expect(appStore.activeSessions.count == 18)

            await appStore.toggleDemoMode(false)
            #expect(!appStore.isDemoMode)
            #expect(appStore.activeSessions.count == 2)
            #expect(appStore.activeSessions.allSatisfy { !$0.isDemo })
        }

        let persisted = try await localStore.loadAllSessions()
        #expect(persisted.count == 2)
        #expect(Set(persisted.map(\.id)) == Set([real1.id, real2.id]))
        #expect(persisted.allSatisfy { !$0.isDemo })
    }

    @MainActor
    @Test("Ambiguous workout confirmation (indoor vs outdoor), offset matching, deleted HK warning, and unit switching")
    func appStoreEdgeCaseWorkflows() async throws {
        let dir = makeStressTempDir("runlab-workflows")
        defer { try? FileManager.default.removeItem(at: dir) }
        let localStore = LocalSessionStore(rootDirectory: dir)
        let health = StressMockHealthService()

        let wStart = fixedNow.addingTimeInterval(-3600)
        let wEnd = wStart.addingTimeInterval(1800)
        let hr = stride(from: 0.0, through: 1800.0, by: 5.0).map {
            HeartRateSample(timestamp: wStart.addingTimeInterval($0), bpm: 150)
        }

        let ambiguousIndoorID = UUID()
        let ambiguousOutdoorID = UUID()
        let matchHKID = UUID()

        let ambiguousIndoor = HealthKitWorkoutRecord(
            id: ambiguousIndoorID,
            startDate: wStart.addingTimeInterval(-10_000),
            endDate: wStart.addingTimeInterval(-8200),
            indoorClassification: .ambiguousNeedsReview,
            watchTotalDistanceMeters: 4000,
            heartRateSamples: []
        )
        let ambiguousOutdoor = HealthKitWorkoutRecord(
            id: ambiguousOutdoorID,
            startDate: wStart.addingTimeInterval(-20_000),
            endDate: wStart.addingTimeInterval(-18_200),
            indoorClassification: .ambiguousNeedsReview,
            watchTotalDistanceMeters: 4000,
            heartRateSamples: []
        )
        let matchHK = HealthKitWorkoutRecord(
            id: matchHKID,
            startDate: wStart,
            endDate: wEnd,
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 4900,
            heartRateSamples: hr
        )

        await health.setDelta(HealthSyncDelta(
            addedOrUpdatedWorkouts: [ambiguousIndoor, ambiguousOutdoor, matchHK],
            syncedAt: fixedNow
        ))

        let appStore = RunLabAppStore(store: localStore, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await appStore.bootstrap()
        await appStore.requestHealthAccessAndSync()

        #expect(appStore.ambiguousWorkouts.count == 2)
        let indoorSessionID = try #require(appStore.realSessions.first { $0.healthKitWorkout?.id == ambiguousIndoorID }?.id)
        let outdoorSessionID = try #require(appStore.realSessions.first { $0.healthKitWorkout?.id == ambiguousOutdoorID }?.id)
        let hkSessionID = try #require(appStore.realSessions.first { $0.healthKitWorkout?.id == matchHKID }?.id)

        try await appStore.confirmAmbiguousIndoorWorkout(sessionID: indoorSessionID, isIndoor: true)
        try await appStore.confirmAmbiguousIndoorWorkout(sessionID: outdoorSessionID, isIndoor: false)
        #expect(appStore.ambiguousWorkouts.isEmpty)
        #expect(appStore.session(byID: indoorSessionID)?.healthKitWorkout?.indoorClassification == .confirmedIndoor)
        #expect(appStore.session(byID: outdoorSessionID)?.healthKitWorkout?.indoorClassification == .confirmedOutdoor)

        // Add unmatched .ftmsLive treadmill session shifted by +12s (so clockOffsetSeconds = -12 aligns it)
        let tmStart = wStart.addingTimeInterval(12)
        let tmSamples = stride(from: 0, through: 1800, by: 5).map { t in
            TreadmillSample(
                timestamp: tmStart.addingTimeInterval(Double(t)),
                elapsedMonotonicSeconds: Double(t),
                speedMetersPerSecond: 3.0,
                inclinePercent: 1.5,
                cumulativeDistanceMeters: Double(t) * 3.0
            )
        }
        let tmRecord = TreadmillSessionRecord(
            startDate: tmStart,
            endDate: tmStart.addingTimeInterval(1800),
            captureMode: .ftmsLive,
            machineLabel: "Stress T6",
            samples: tmSamples,
            totalDistanceMeters: 5400,
            totalDistanceProvenance: .treadmillMeasured
        )
        let tmWrapper = try await appStore.saveRecordedTreadmillSession(tmRecord, title: "Live Belt Run")
        let countBeforeMatch = appStore.realSessions.count
        #expect(appStore.unmatchedHealthWorkouts.contains { $0.id == hkSessionID })
        #expect(appStore.unmatchedTreadmillSessions.contains { $0.id == tmWrapper.id })

        let merged = try await appStore.confirmSessionMatch(
            workoutSessionID: hkSessionID,
            treadmillSessionID: tmWrapper.id,
            clockOffsetSeconds: -12
        )
        #expect(appStore.realSessions.count == countBeforeMatch - 1)
        #expect(merged.id == hkSessionID)
        #expect(merged.matchMetadata?.clockOffsetSeconds == -12)
        let mergedAnalysis = try #require(appStore.analysis(for: hkSessionID))
        #expect(mergedAnalysis.flatEquivalent.isAvailable)
        #expect(mergedAnalysis.efficiency.isAvailable)

        // Unit switching updates personalRecords formatted strings immediately
        await appStore.updateUnits(.imperial)
        let imperialLongest = try #require(appStore.runningStats.personalRecords.first { $0.category == .longestDistance })
        #expect(imperialLongest.formattedPrimary.hasSuffix("mi"))

        await appStore.updateUnits(.metric)
        let metricLongest = try #require(appStore.runningStats.personalRecords.first { $0.category == .longestDistance })
        #expect(metricLongest.formattedPrimary.hasSuffix("km"))

        // Deleting the matched HealthKit workout on sync preserves the treadmill session and sets .warning notice
        await health.setDelta(HealthSyncDelta(
            deletedWorkoutIDs: [matchHKID],
            syncedAt: fixedNow.addingTimeInterval(60)
        ))
        await appStore.syncHealthKit(forceFullRefresh: false)
        let preserved = try #require(appStore.session(byID: hkSessionID))
        #expect(preserved.healthKitWorkout == nil)
        #expect(preserved.treadmillSession?.totalDistanceMeters == 5400)
        #expect(appStore.statusNotice?.tone == .warning)
    }

    @MainActor
    @Test("TreadmillCaptureViewModel defaults to a 5000-packet diagnostic buffer, caps strictly at maxDiagnosticPackets, records signalStale->signalResumed gaps, and skips paused samples")
    func captureViewModelDiagnosticsStaleAndPause() async throws {
        #expect(TreadmillCaptureViewModel.defaultMaxDiagnosticPackets == 5_000)
        let ble = ControlledBLEClient()
        var now = fixedNow
        let vm = TreadmillCaptureViewModel(liveClient: ble, maxDiagnosticPackets: 100, nowProvider: { now })
        let device = DiscoveredTreadmill(id: UUID(), name: "Stress T6", rssi: -45, advertisesFTMS: true)
        await vm.connect(to: device)
        let connected = await waitUntil { vm.isConnected }
        #expect(connected)

        // 1. Diagnostic packet ring buffer caps strictly at 100 packets even when 250 arrive
        for i in 0..<250 {
            ble.emit(.diagnosticPacket(BLEDiagnosticPacket(
                receivedAt: fixedNow.addingTimeInterval(Double(i)),
                characteristicUUID: FTMSConstants.treadmillDataUUID,
                rawHex: String(format: "%02X", i & 0xFF),
                summary: "Packet \(i)"
            )))
        }
        let drained = await waitUntil { vm.diagnosticPackets.first?.summary == "Packet 249" }
        #expect(drained)
        #expect(vm.diagnosticPackets.count == 100)
        #expect(vm.diagnosticPackets.first?.summary == "Packet 249")
        #expect(vm.diagnosticPackets.last?.summary == "Packet 150")

        // 2. signalStale -> signalResumed appends an interruption interval, pause/resume skips samples and records pause window
        vm.startRecording()
        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow,
            elapsedMonotonicSeconds: 0,
            speedMetersPerSecond: 3.0,
            inclinePercent: 1.0,
            cumulativeDistanceMeters: 0
        )))
        let gotFirst = await waitUntil { vm.recordedSampleCount == 1 }
        #expect(gotFirst)

        let staleStart = fixedNow.addingTimeInterval(5)
        let staleEnd = fixedNow.addingTimeInterval(17)
        ble.emit(.signalStale(since: staleStart))
        let wentStale = await waitUntil { vm.isSignalStale }
        #expect(wentStale)
        ble.emit(.signalResumed(at: staleEnd))
        let resumedSignal = await waitUntil { !vm.isSignalStale }
        #expect(resumedSignal)

        // Pause, send 2 samples (must be skipped), resume, send 1 final sample
        now = fixedNow.addingTimeInterval(20)
        vm.pauseRecording()
        #expect(vm.isPaused)
        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow.addingTimeInterval(20),
            elapsedMonotonicSeconds: 20,
            speedMetersPerSecond: 3.5,
            inclinePercent: 2.0,
            cumulativeDistanceMeters: 60
        )))
        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow.addingTimeInterval(25),
            elapsedMonotonicSeconds: 25,
            speedMetersPerSecond: 3.5,
            inclinePercent: 2.0,
            cumulativeDistanceMeters: 77.5
        )))
        let countedPausedPackets = await waitUntil { vm.packetCount == 3 }
        #expect(countedPausedPackets)
        #expect(vm.recordedSampleCount == 1)

        now = fixedNow.addingTimeInterval(25)
        vm.resumeRecording()
        #expect(!vm.isPaused)

        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow.addingTimeInterval(30),
            elapsedMonotonicSeconds: 30,
            speedMetersPerSecond: 3.0,
            inclinePercent: 1.0,
            cumulativeDistanceMeters: 90
        )))
        let gotFinal = await waitUntil { vm.recordedSampleCount == 2 }
        #expect(gotFinal)

        now = fixedNow.addingTimeInterval(30)
        let record = try #require(await vm.stopAndFinalize(machineLabel: "Stress T6"))
        #expect(record.samples.count == 2)
        #expect(record.totalDistanceMeters == 75)
        // Must contain both the signalStale->signalResumed window and the pause->resume window
        #expect(record.interruptionIntervals.count == 2)
        #expect(record.interruptionIntervals.contains {
            $0.start == staleStart && $0.end == staleEnd
        })
        #expect(record.interruptionIntervals.contains {
            $0.start != staleStart && $0.duration >= 0.01
        })
    }
}
