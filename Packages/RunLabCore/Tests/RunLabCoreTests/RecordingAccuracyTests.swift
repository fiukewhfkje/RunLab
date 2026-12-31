import Foundation
import Testing
@testable import RunLabCore

@Suite("Recording accuracy")
struct RecordingAccuracyTests {
    let fixtures = AnalyticsEngineTests()

    @Test func disconnectDoesNotShortenWorkoutOrPassCoverage() throws {
        let run = fixtures.run(600, grade: { _ in 2 })
        var belt = try #require(run.treadmillSession)
        var watch = try #require(run.healthKitWorkout)
        let gap = TimeIntervalWindow(start: belt.startDate.addingTimeInterval(150), end: belt.startDate.addingTimeInterval(450))
        belt.interruptionIntervals = [gap]
        belt.samples.removeAll { gap.start < $0.timestamp && $0.timestamp < gap.end }
        let matched = SessionMatcher.confirmMatch(workout: watch, treadmill: belt)
        #expect(matched.activeDurationSeconds == 600)
        #expect(WorkoutAnalyzer.analyze(session: matched).averageSpeedMetersPerSecond == 3)
        #expect(!FlatEquivalentPaceEngine.evaluate(session: matched).isAvailable)
        #expect(!FlatEquivalentPaceEngine.evaluate(session: .init(treadmillSession: belt)).isAvailable)
        watch.pauseIntervals = [gap]
        watch.activeDurationSeconds = 300
        belt.manualPauseIntervals = [gap]
        belt.normalizeRecordedDistance()
        let paused = SessionMatcher.confirmMatch(workout: watch, treadmill: belt)
        #expect(paused.activeDurationSeconds == 300)
        #expect(paused.primaryDistanceMeters?.value == 900)
        #expect(FlatEquivalentPaceEngine.evaluate(session: paused).value?.actualDurationSeconds == 300)
    }

    @Test func startsAtFirstCounterAndExcludesOnlyManualPauses() throws {
        var belt = try #require(fixtures.run(100, speed: { _ in 2 }).treadmillSession)
        for i in belt.samples.indices {
            belt.samples[i].cumulativeDistanceMeters = 500 + 2 * belt.samples[i].elapsedMonotonicSeconds
        }
        var withoutPause = belt
        withoutPause.normalizeRecordedDistance()
        #expect(withoutPause.totalDistanceMeters == 200)
        belt.manualPauseIntervals = [.init(start: belt.startDate.addingTimeInterval(12), end: belt.startDate.addingTimeInterval(27))]
        belt.normalizeRecordedDistance()
        #expect(belt.samples.first?.cumulativeDistanceMeters == 0)
        #expect(belt.samples.last?.cumulativeDistanceMeters == 170)
        #expect(belt.totalDistanceMeters == 170)
    }

    @Test func warmupDoesNotJumpAtSixMinutes() {
        for seconds in [300, 330, 355, 360] {
            let run = fixtures.run(seconds, hr: { $0 < seconds - 55 ? 150 : nil })
            #expect(VO2MaxEstimator.estimateSingleRun(session: run, profile: fixtures.profile).isAvailable)
        }
        let missingTail = fixtures.run(355, hr: { $0 < 270 ? 150 : nil })
        #expect(!VO2MaxEstimator.estimateSingleRun(session: missingTail, profile: fixtures.profile).isAvailable)
    }

    @Test func savedSignalLossIsTrimmedInMemoryAndDuringSync() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)
        let run = fixtures.run(240)
        var belt = try #require(run.treadmillSession)
        var watch = try #require(run.healthKitWorkout)
        watch.lastSyncedAt = fixtures.date
        let gap = TimeIntervalWindow(start: fixtures.date.addingTimeInterval(30), end: fixtures.date.addingTimeInterval(45))
        let pause = TimeIntervalWindow(start: fixtures.date.addingTimeInterval(90), end: fixtures.date.addingTimeInterval(100))
        belt.manualPauseIntervals = [pause]
        belt.endDate.addTimeInterval(143)
        belt.interruptionIntervals = [gap, pause, .init(start: watch.endDate.addingTimeInterval(0.05), end: belt.endDate)]
        let saved = SessionMatcher.confirmMatch(workout: watch, treadmill: belt, confirmedAt: fixtures.date)
        try await store.saveSession(saved)
        let url = root.appendingPathComponent("sessions/\(saved.id.uuidString.lowercased()).json")
        let original = try Data(contentsOf: url)
        let loaded = try #require(try await store.loadAllSessions().first)
        #expect(loaded.endDate == watch.endDate)
        #expect(loaded.treadmillSession?.interruptionIntervals == [gap, pause])
        #expect(loaded.treadmillSession?.manualPauseIntervals == [pause])
        #expect(loaded.matchMetadata?.overlapRatio == 1)
        #expect(try Data(contentsOf: url) == original)
        try await store.applyHealthChange(id: loaded.id, expected: loaded, replacement: loaded)
        let reread = try #require(try await store.loadAllSessions().first)
        #expect(reread == loaded)
    }

    @Test func explicitFinalPauseSurvivesSignalLoss() throws {
        var belt = try #require(fixtures.run(240).treadmillSession)
        let pause = TimeIntervalWindow(start: belt.endDate, end: belt.endDate.addingTimeInterval(20))
        belt.manualPauseIntervals = [pause]
        belt.endDate.addTimeInterval(143)
        belt.interruptionIntervals = [.init(start: pause.start, end: belt.endDate)]
        belt.trimTrailingSignalLoss()
        #expect(belt.endDate == pause.end)
        #expect(belt.interruptionIntervals == [pause])
    }

    @Test func subsecondSamplesSurviveReloadAndConcurrentEditWins() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)
        var session = fixtures.run(10)
        session.treadmillSession?.samples[0].timestamp = fixtures.date.addingTimeInterval(0.25)
        session.treadmillSession?.samples[1].timestamp = fixtures.date.addingTimeInterval(0.75)
        try await store.saveSession(session)
        let loaded = try #require(try await store.loadAllSessions().first)
        let samples = try #require(loaded.treadmillSession?.samples)
        #expect(samples[1].timestamp.timeIntervalSince(samples[0].timestamp) == 0.5)
        let csv = CSVExporter().exportSessionCSV(loaded, analysis: nil)
        #expect(csv.contains(".250Z") && csv.contains(".750Z"))
        var edited = loaded
        edited.notes = "Keep this"
        try await store.saveSession(edited)
        await #expect(throws: LocalStoreError.self) {
            try await store.applyHealthChange(id: loaded.id, expected: loaded, replacement: nil)
        }
        #expect(try await store.loadAllSessions().first?.notes == "Keep this")
    }
}
