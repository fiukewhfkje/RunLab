import Foundation
import Testing
@testable import RunLabCore

@Suite("Wave 3 audit regressions")
struct AuditRegressionTests {
    let fixtures = AnalyticsEngineTests()

    @Test func manualTraceAndGradeBounds() throws {
        var session = fixtures.manual()
        let trace = WorkoutAnalyzer.synchronizedTrace(session: session)
        #expect(trace.count == 1800)
        #expect(trace.allSatisfy { !$0.isGap && $0.heartRateBPM == 150 && $0.speedMetersPerSecond == nil })
        let slice = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 10, endElapsedSeconds: 30)
        #expect(slice.distanceMeters == nil)
        #expect(slice.averageHeartRateBPM == 150)
        #expect(!RaceTimePredictor.predict(sessions: [session], profile: fixtures.profile, referenceDate: fixtures.date).isAvailable)
        for grade in [-100.0, 100] {
            session.treadmillSession?.manualEntry?.averageInclinePercent = grade
            let result = try #require(FlatEquivalentPaceEngine.evaluate(session: session).value)
            #expect(result.averageInclinePercent == (grade < 0 ? -15 : 30))
        }
    }

    @Test func watchSegmentExcludesPausesDuplicatesAndUnrecordedDistance() {
        let start = fixtures.date
        let end = start.addingTimeInterval(60)
        var watch = HealthKitWorkoutRecord(startDate: start, endDate: end)
        watch.pauseIntervals = [.init(start: start.addingTimeInterval(20), end: start.addingTimeInterval(30))]
        let sample = QuantityIntervalSample(start: start, end: end, value: 180)
        watch.watchDistanceSamples = [sample, sample]
        func segment(_ workout: HealthKitWorkoutRecord) -> SegmentAnalysisResult {
            WorkoutAnalyzer.analyzeSegment(session: .init(healthKitWorkout: workout), startElapsedSeconds: 0, endElapsedSeconds: 60)
        }
        #expect(segment(watch).distanceMeters == 150)
        let intervals = SplitCalculator.watchDistanceIntervals(watch, pauses: watch.pauseIntervals)
        #expect(intervals.map(\.value) == [60, 90])
        watch.watchDistanceSamples = [.init(start: start, end: start.addingTimeInterval(40), value: 120)]
        #expect(segment(watch).distanceMeters == nil)
        #expect(segment(watch).averageSpeedMetersPerSecond == nil)
        watch.watchRunningSpeedSamples = [.init(start: start, end: end, value: 3)]
        watch.watchRunningSpeedSamples += watch.watchRunningSpeedSamples
        let speeds = SourceDeduplicator.runningSpeedIntervals(watch, pauses: watch.pauseIntervals)
        #expect(speeds.map(\.value) == [3, 3])
        #expect(speeds.map(\.duration) == [20, 30])
        #expect(segment(watch).averageSpeedMetersPerSecond == 3)
        #expect(segment(watch).distanceMeters == nil)
    }

    @Test func traceDistinguishesManualPausesAndDropouts() {
        var run = fixtures.run(90)
        let start = fixtures.date
        run.treadmillSession?.manualPauseIntervals = [.init(start: start, end: start.addingTimeInterval(10))]
        run.treadmillSession?.interruptionIntervals = [.init(start: start.addingTimeInterval(30), end: start.addingTimeInterval(40))]
        let trace = WorkoutAnalyzer.synchronizedTrace(session: run)
        #expect(trace[5].qualityFlag == .paused)
        #expect(trace[35].qualityFlag == .gap)
        #expect(trace[45].qualityFlag == .good)
    }

    @MainActor @Test func deleteAllCannotRaceRecordingSave() async throws {
        let store = MockSessionStore()
        let app = RunLabAppStore(store: store, healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        await store.onSave { [weak app] in
            do {
                try await app?.deleteAllRealSessions()
                Issue.record("Delete All started during a recording save")
            } catch LocalStoreError.writeFailed {
            } catch {
                Issue.record(error)
            }
        }
        let record = try #require(fixtures.run(90).treadmillSession)
        let saved = try await app.saveRecordedTreadmillSession(record)
        #expect(app.session(byID: saved.id) != nil)
        try await app.deleteAllRealSessions()
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
    }

    @MainActor @Test func settingsSurviveTransientReadFailureAtLaunch() async throws {
        let store = MockSessionStore()
        var preferences = AppPreferences()
        preferences.profile.ageYears = 42
        try await store.savePreferences(preferences)
        await store.failNextPreferenceRead()
        let app = RunLabAppStore(store: store, healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        let changed = await app.editProfile { $0.customMaxHeartRateBPM = 188 }
        #expect(changed)
        await app.updateUnits(.metric)
        let saved = try await store.loadPreferences()
        #expect(saved.profile.ageYears == 42)
        #expect(saved.profile.customMaxHeartRateBPM == 188)
        #expect(saved.units == .metric)
    }

    @MainActor @Test func inclineEntryPreservesPausedWatchWindow() async throws {
        var watch = try #require(fixtures.run(600).healthKitWorkout)
        watch.pauseIntervals = [.init(start: watch.startDate, end: watch.startDate.addingTimeInterval(320))]
        watch.activeDurationSeconds = 280
        let run = MatchedRunSession(healthKitWorkout: watch)
        let app = RunLabAppStore(store: MockSessionStore(sessions: [run]), healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        let saved = try await app.saveManualConsoleEntry(forSessionID: run.id, title: "Incline", startDate: watch.startDate,
                                                        durationSeconds: 280, entry: .init(totalDistanceMeters: 850, averageInclinePercent: 2))
        #expect(saved.treadmillSession?.endDate == watch.endDate)
        #expect(saved.matchMetadata?.matchedMovingIntervals.last?.end == watch.endDate)
        #expect(saved.activeDurationSeconds == 280)
    }

    @Test func segmentFractionalEdgesAndGaps() throws {
        var session = fixtures.run(600, speed: { $0 < 300 ? 2 : 4 }, grade: { _ in 2 }, hr: { $0 < 300 ? 140 : 160 })
        let result = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 149.5, endElapsedSeconds: 450.5)
        #expect(result.durationSeconds == 301)
        #expect(result.distanceMeters == 903)
        #expect(result.averageSpeedMetersPerSecond == 3)
        #expect(result.averageInclinePercent == 2)
        #expect(result.averageHeartRateBPM == 150)
        #expect(result.peakHeartRateBPM == 160)
        #expect(result.efficiencyMetersPerBeat == 1.2)
        #expect(result.sampleCoverageRatio == 1)
        #expect(!result.hasGap)
        #expect(result.provenance == .derived)
        let flat = try #require(result.flatEquivalentDurationSeconds)
        #expect(abs(flat - 301 / FlatEquivalentPaceEngine.costRatio(inclinePercent: 2)) < 1e-8)
        let start = fixtures.date
        session.treadmillSession?.interruptionIntervals = [
            .init(start: start.addingTimeInterval(-10), end: start.addingTimeInterval(20)),
            .init(start: start.addingTimeInterval(10), end: start.addingTimeInterval(30))
        ]
        session.healthKitWorkout?.activeDurationSeconds = 570
        #expect(RunData(session).whole)
        let gap = WorkoutAnalyzer.analyzeSegment(session: session, startElapsedSeconds: 0, endElapsedSeconds: 60)
        #expect(gap.hasGap && gap.sampleCoverageRatio == 0.5)
        #expect(gap.distanceMeters == nil)
    }

    private func progression() -> MatchedRunSession {
        fixtures.run(750, speed: { [2.5, 2.8, 3.1, 3.4, 2.6][min(4, $0 / 150)] },
                     hr: { [120, 130, 140, 150, 125][min(4, $0 / 150)] })
    }

    @Test func cooldownAndMidpoint() {
        let run = progression()
        #expect(VO2MaxEstimator.estimate(session: run, profile: fixtures.profile).value?.stageCount == 4)
        #expect(!VO2MaxEstimator.estimateFromStages(VO2MaxEstimator.extractSteadyStages(from: run), profile: fixtures.profile).isAvailable)
        let gap = fixtures.run(1200, hr: { (570..<630).contains($0) ? nil : 150 })
        #expect(!CardiacDriftAnalyzer.analyze(session: gap).isAvailable)
    }

    @Test func cadenceExcludesPausedAndOverlappingSteps() throws {
        var run = fixtures.run(120)
        let source = try #require(run.healthKitWorkout?.source)
        let start = run.startDate
        let pause = TimeIntervalWindow(start: start.addingTimeInterval(40), end: start.addingTimeInterval(60))
        run.healthKitWorkout?.pauseIntervals = [pause]
        run.healthKitWorkout?.activeDurationSeconds = 100
        run.healthKitWorkout?.stepCountSamples = [
            .init(start: start, end: start.addingTimeInterval(50), value: 125, source: source),
            .init(start: pause.start, end: pause.end, value: 50, source: source),
            .init(start: pause.end, end: start.addingTimeInterval(120), value: 150, source: source)
        ]
        let result = try #require(BiomechanicsAnalyzer.analyze(session: run).value)
        #expect(result.totalSteps == 250)
        #expect(result.cadenceStepsPerMinute == 150)
    }

    @Test func sparseStepsAndMistimedRecovery() throws {
        var run = fixtures.run(360, speed: { (60..<135).contains($0) || (210..<270).contains($0) ? 3 : 2 })
        let watch = try #require(run.healthKitWorkout?.source)
        run.healthKitWorkout?.stepCountSamples = [0.0, 90].map { offset in
            .init(start: fixtures.date.addingTimeInterval(offset), end: fixtures.date.addingTimeInterval(offset + 140),
                  value: 350, source: watch)
        }
        let steps = try #require(BiomechanicsAnalyzer.analyze(session: run).value)
        #expect(steps.averageStepLengthMeters == nil)
        #expect(steps.totalSteps == 575)
        run.healthKitWorkout?.heartRateSamples.removeAll { $0.timestamp == fixtures.date.addingTimeInterval(165) }
        run.healthKitWorkout?.heartRateSamples.append(.init(timestamp: fixtures.date.addingTimeInterval(161), bpm: 135))
        let first = try #require(IntervalDetector.detect(session: run).value?.intervals.first)
        #expect(first.heartRateRecovery30sBPM == nil)
    }

    @MainActor @Test func guardManualWritesAndMatchAcrossModeSwitch() async throws {
        let session = fixtures.run(30)
        let watch = MatchedRunSession(healthKitWorkout: session.healthKitWorkout)
        let belt = MatchedRunSession(treadmillSession: session.treadmillSession)
        let store = MockSessionStore(sessions: [watch, belt])
        let app = RunLabAppStore(store: store, healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        for id in [UUID(), belt.id] {
            do {
                _ = try await app.saveManualConsoleEntry(forSessionID: id, title: "Test", startDate: fixtures.date,
                                                        durationSeconds: 60, entry: .init(totalDistanceMeters: 200))
                Issue.record("Expected manual write rejection")
            } catch LocalStoreError.writeFailed {}
        }
        #expect(try await store.loadAllSessions().count == 2)
        await app.toggleDemoMode(true)
        let demoID = try #require(app.demoSessions.first { $0.treadmillSession != nil }?.id)
        do {
            _ = try await app.confirmSessionMatch(workoutSessionID: watch.id, treadmillSessionID: demoID)
            Issue.record("Expected cross-mode match rejection")
        } catch LocalStoreError.writeFailed {}
        await app.toggleDemoMode(false)
        await store.onSave { [weak app] in await app?.toggleDemoMode(true) }
        let merged = try await app.confirmSessionMatch(workoutSessionID: watch.id, treadmillSessionID: belt.id)
        #expect(app.isDemoMode && !merged.isDemo)
        #expect(try await store.loadAllSessions() == [merged])
        #expect(app.demoSessions.count == 18)
    }

    @MainActor @Test func syncPreservesClassificationAndCoalesces() async throws {
        var watch = try #require(fixtures.run(30).healthKitWorkout)
        watch.indoorClassification = .confirmedIndoor
        let store = MockSessionStore(sessions: [.init(healthKitWorkout: watch)])
        watch.indoorClassification = .ambiguousNeedsReview
        let new = try #require(fixtures.run(60).healthKitWorkout)
        let health = MockHealthKitService(delta: .init(addedOrUpdatedWorkouts: [watch, new], detectedAgeYears: 99,
                                                       detectedRestingHeartRateBPM: 55))
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        await store.onSave { [weak app] in
            guard await health.fetchCount == 1 else { return }
            await app?.syncHealthKit()
            await app?.syncHealthKit(forceFullRefresh: true)
        }
        await app.syncHealthKit()
        #expect(await health.fetchCount == 2)
        #expect(await health.refreshedWorkoutIDs.isEmpty)
        #expect(app.realSessions.first { $0.healthKitWorkout?.id == watch.id }?.healthKitWorkout?.indoorClassification == .confirmedIndoor)
        #expect(app.preferences.profile.ageYears == nil)
        #expect(app.preferences.profile.restingHeartRateBPM == 55)
        #expect(try await store.loadPreferences().profile.restingHeartRateBPM == 55)
    }

    @MainActor @Test func singleRunExpiry() async throws {
        for days in [56, 57] {
            let store = MockSessionStore(sessions: [progression()])
            try await store.savePreferences(.init(profile: fixtures.profile))
            let now = fixtures.date.addingTimeInterval(Double(days) * 86400)
            let app = RunLabAppStore(store: store, healthService: MockHealthKitService(delta: .init()), nowProvider: { now })
            await app.bootstrap()
            #expect(app.longitudinalVO2Max.isAvailable == (days == 56))
        }
    }

    @Test func syntheticQuarantineAndExport() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalSessionStore(rootDirectory: dir)
        var session = fixtures.run(30)
        session.treadmillSession?.captureMode = .syntheticDemo
        await #expect(throws: LocalStoreError.demoSessionRejected) { try await store.saveSession(session) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: dir.appendingPathComponent("sessions/bad.json"))
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(await store.storageSummary().quarantineCount == 1)
        let exporter = CSVExporter()
        session.treadmillSession?.samples = []
        let csv = exporter.exportSessionCSV(session, analysis: WorkoutAnalyzer.analyze(session: session))
        let row = try #require(exporter.parseCSV(csv).first { $0.contains("flat_equivalent_duration") })
        #expect(row.contains("experimental_estimate"))
        let file = try exporter.exportToTemporaryFile(csv: csv, filename: "test.csv")
        defer { exporter.cleanupTemporaryExport(at: file) }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: folder.path)
        exporter.sweepOrphanedTemporaryExports()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func orphanSweepCoversReportBLEAndShareExports() throws {
        let fm = FileManager.default
        let staleDate = Date().addingTimeInterval(-7200)
        let dirs = [
            fm.temporaryDirectory.appendingPathComponent("runlab-report-\(UUID().uuidString)", isDirectory: true),
            fm.temporaryDirectory.appendingPathComponent("runlab-ble-log-\(UUID().uuidString)", isDirectory: true),
            fm.temporaryDirectory.appendingPathComponent("runlab-share-\(UUID().uuidString)", isDirectory: true)
        ]
        let legacyPNG = fm.temporaryDirectory.appendingPathComponent("runlab-summary-2026-12-29-\(UUID().uuidString.prefix(8)).png")
        defer {
            for d in dirs { try? fm.removeItem(at: d) }
            try? fm.removeItem(at: legacyPNG)
        }
        for d in dirs {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: d.appendingPathComponent("payload.txt"))
            try fm.setAttributes([.modificationDate: staleDate], ofItemAtPath: d.path)
        }
        try Data("png".utf8).write(to: legacyPNG)
        try fm.setAttributes([.modificationDate: staleDate], ofItemAtPath: legacyPNG.path)

        CSVExporter().sweepOrphanedTemporaryExports()
        for d in dirs {
            #expect(!fm.fileExists(atPath: d.path))
        }
        #expect(!fm.fileExists(atPath: legacyPNG.path))
    }

    @Test func displayHeartRateUsesValidTreadmillOnlyWhenWatchUnavailable() {
        let start = fixtures.date
        let end = start.addingTimeInterval(60)
        func sample(_ offset: TimeInterval, _ bpm: Double?, quality: QualityFlag = .good) -> TreadmillSample {
            TreadmillSample(
                timestamp: start.addingTimeInterval(offset),
                elapsedMonotonicSeconds: max(0, offset),
                treadmillHeartRateBPM: bpm,
                qualityFlag: quality
            )
        }

        var belt = TreadmillSessionRecord(
            startDate: start,
            endDate: end,
            captureMode: .ftmsLive,
            samples: [
                sample(-1, 200),
                sample(0, 140),
                sample(2, nil),
                sample(4, 0),
                sample(6, -10),
                sample(8, .nan),
                sample(9, .infinity),
                sample(10, 24),
                sample(11, 255),
                sample(12, 160, quality: .partial),
                sample(15, 190),
                sample(20, 195),
                sample(25, 185, quality: .stale),
                sample(26, 185, quality: .insufficientData),
                sample(27, 185, quality: .paused),
                sample(28, 185, quality: .gap),
                sample(35, 130),
                sample(40, 199),
                sample(45, 150, quality: .gap),
                sample(60, 170),
                sample(61, 200)
            ],
            interruptionIntervals: [
                TimeIntervalWindow(start: start.addingTimeInterval(35), end: start.addingTimeInterval(45))
            ]
        )
        belt.manualPauseIntervals = [
            TimeIntervalWindow(start: start.addingTimeInterval(15), end: start.addingTimeInterval(25))
        ]

        let treadmillOnly = MatchedRunSession(title: "Treadmill Run", treadmillSession: belt)
        #expect(!treadmillOnly.hasDistinctDisplayTitle)
        let treadmillAnalysis = WorkoutAnalyzer.analyze(session: treadmillOnly)
        #expect(treadmillAnalysis.averageHeartRateBPM == nil)
        #expect(WorkoutAnalyzer.displayHeartRate(session: treadmillOnly, analysis: nil)
            == WorkoutHeartRateDisplay(averageBPM: 150, source: .treadmill))
        #expect(WorkoutAnalyzer.displayHeartRate(session: treadmillOnly, analysis: treadmillAnalysis)
            == WorkoutHeartRateDisplay(averageBPM: 150, source: .treadmill))

        let invalidOnly = MatchedRunSession(treadmillSession: TreadmillSessionRecord(
            startDate: start,
            endDate: end,
            captureMode: .ftmsLive,
            samples: [sample(0, 0), sample(5, nil), sample(10, 255)]
        ))
        #expect(WorkoutAnalyzer.displayHeartRate(session: invalidOnly, analysis: nil) == nil)

        let manualOnly = MatchedRunSession(treadmillSession: TreadmillSessionRecord(
            startDate: start,
            endDate: end,
            captureMode: .manualConsole,
            manualEntry: ManualConsoleEntry(totalDistanceMeters: 3000)
        ))
        #expect(WorkoutAnalyzer.displayHeartRate(session: manualOnly, analysis: nil) == nil)

        let matchedWithWatchHR = fixtures.run(60, hr: { _ in 152 })
        var matchedBelt = matchedWithWatchHR.treadmillSession!
        matchedBelt.samples = matchedBelt.samples.map {
            var updated = $0
            updated.treadmillHeartRateBPM = 135
            return updated
        }
        let matchedBoth = MatchedRunSession(
            healthKitWorkout: matchedWithWatchHR.healthKitWorkout,
            treadmillSession: matchedBelt
        )
        #expect(WorkoutAnalyzer.displayHeartRate(session: matchedBoth, analysis: nil)
            == WorkoutHeartRateDisplay(averageBPM: 152, source: .watch))
        #expect(WorkoutAnalyzer.displayHeartRate(session: matchedBoth, analysis: WorkoutAnalyzer.analyze(session: matchedBoth))
            == WorkoutHeartRateDisplay(averageBPM: 152, source: .watch))

        var watchNoHR = HealthKitWorkoutRecord(
            startDate: start.addingTimeInterval(10),
            endDate: start.addingTimeInterval(70),
            pauseIntervals: [TimeIntervalWindow(start: start.addingTimeInterval(20), end: start.addingTimeInterval(30))],
            heartRateSamples: []
        )
        let offsetBelt = TreadmillSessionRecord(
            startDate: start,
            endDate: end,
            captureMode: .ftmsLive,
            samples: [sample(5, 140), sample(15, 190), sample(25, 160)]
        )
        let matchedNoWatchHR = MatchedRunSession(
            healthKitWorkout: watchNoHR,
            treadmillSession: offsetBelt,
            matchMetadata: SessionMatchMetadata(overlapSeconds: 60, overlapRatio: 1, clockOffsetSeconds: 10)
        )
        #expect(WorkoutAnalyzer.displayHeartRate(session: matchedNoWatchHR, analysis: WorkoutAnalyzer.analyze(session: matchedNoWatchHR))
            == WorkoutHeartRateDisplay(averageBPM: 150, source: .treadmill))

        watchNoHR.activity = .walking
        watchNoHR.workoutAverageHeartRateBPM = 0
        watchNoHR.heartRateSamples = [HeartRateSample(timestamp: start.addingTimeInterval(15), bpm: 112)]
        let invalidSummaryWalk = MatchedRunSession(
            healthKitWorkout: watchNoHR,
            treadmillSession: offsetBelt,
            matchMetadata: SessionMatchMetadata(overlapSeconds: 60, overlapRatio: 1, clockOffsetSeconds: 10)
        )
        #expect(WorkoutAnalyzer.displayHeartRate(session: invalidSummaryWalk, analysis: WorkoutAnalyzer.analyze(session: invalidSummaryWalk))
            == WorkoutHeartRateDisplay(averageBPM: 112, source: .watch))
    }
}
