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

    @Test func sparseStepsAndMistimedRecovery() throws {
        var run = fixtures.run(360, speed: { (60..<135).contains($0) || (210..<270).contains($0) ? 3 : 2 })
        let watch = try #require(run.healthKitWorkout?.source)
        run.healthKitWorkout?.stepCountSamples = [0.0, 90].map { offset in
            .init(start: fixtures.date.addingTimeInterval(offset), end: fixtures.date.addingTimeInterval(offset + 140),
                  value: 350, source: watch)
        }
        let steps = try #require(BiomechanicsAnalyzer.analyze(session: run).value)
        #expect(steps.averageStepLengthMeters == nil)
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
}
