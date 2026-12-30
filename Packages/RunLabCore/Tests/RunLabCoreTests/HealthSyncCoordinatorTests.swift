import Foundation
import Testing
@testable import RunLabCore

@Suite("Health sync and Cardio Fitness")
struct HealthSyncCoordinatorTests {
    @Test func wholeRunEstimateRequiresTenValidReadings() {
        let start = Date()
        let profile = UserPhysiologyProfile(ageYears: 30)
        var workout = HealthKitWorkoutRecord(
            startDate: start, endDate: start.addingTimeInterval(1800), watchTotalDistanceMeters: 4800,
            heartRateSamples: (1...10).map {
                HeartRateSample(timestamp: start.addingTimeInterval(Double($0) * 150), bpm: 150)
            }
        )
        func estimate() -> MetricAvailability<VO2MaxEstimate> {
            VO2MaxEstimator.estimateSingleRun(session: MatchedRunSession(healthKitWorkout: workout), profile: profile)
        }
        #expect(estimate().isAvailable)
        workout.heartRateSamples.removeLast()
        #expect(!estimate().isAvailable)
    }

    @MainActor
    @Test func previouslyRequestedAccessAllowsForegroundSync() async {
        let health = RecordingHealthService()
        let app = RunLabAppStore(store: MockSessionStore(), healthService: health)
        await app.bootstrap()
        app.markHealthAuthorizationAlreadyRequested()
        await app.syncIfStale()
        #expect(await health.anchors == [nil])
    }

    @MainActor
    @Test func backdatedRunUpdatesOrderingAndMatchAvailability() async throws {
        let now = Date()
        let watch = MatchedRunSession(healthKitWorkout: HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-600), endDate: now
        ))
        let app = RunLabAppStore(store: MockSessionStore(sessions: [watch]), healthService: RecordingHealthService())
        await app.bootstrap()
        let earlier = try await app.saveRecordedTreadmillSession(TreadmillSessionRecord(
            startDate: now.addingTimeInterval(-1500), endDate: now.addingTimeInterval(-900), captureMode: .ftmsLive
        ))
        #expect(app.activeSessions.map(\.id) == [watch.id, earlier.id])
        #expect(app.hasMatchCandidates(for: watch.id))
        #expect(app.hasMatchCandidates(for: earlier.id))
        try await app.deleteSession(id: earlier.id)
        #expect(!app.hasMatchCandidates(for: watch.id))
    }

    @Test func legacyPreferencesEnableIndoorVO2() throws {
        let preferences = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
        #expect(preferences.syncIndoorVO2ToHealth)
    }

    @Test func onlyCompleteOutdoorHistoryReplacesCachedSamples() async throws {
        let store = MockSessionStore()
        let now = Date()
        let old = OutdoorVO2MaxSample(date: now.addingTimeInterval(-60), vo2MaxMLKgMin: 45)
        let recent = OutdoorVO2MaxSample(date: now, vo2MaxMLKgMin: 46)
        try await store.saveOutdoorVO2Samples([old])

        func sync(_ samples: [OutdoorVO2MaxSample], complete: Bool = false) async throws -> [OutdoorVO2MaxSample] {
            var delta = HealthSyncDelta(outdoorVO2MaxSamples: samples)
            if complete { delta.didFetchOutdoorVO2Max = true }
            _ = try await HealthSyncCoordinator.performSync(healthService: MockHealthKitService(delta: delta), store: store)
            return try await store.loadOutdoorVO2Samples()
        }

        #expect(try await sync([recent]) == [recent, old])
        #expect(try await sync([]) == [recent, old])
        #expect(try await sync([recent], complete: true) == [recent])
        #expect(try await sync([], complete: true).isEmpty)
    }

    @MainActor
    @Test func sameSessionEditsInvalidateAnalyticsEvenAtTheSameTime() async throws {
        let now = Date()
        let app = RunLabAppStore(store: MockSessionStore(), healthService: RecordingHealthService(),
                                 nowProvider: { now })
        var id: UUID?
        for incline in [1.0, 3.0] {
            let session = try await app.saveManualConsoleEntry(
                forSessionID: id, title: "Run", startDate: now.addingTimeInterval(-1800), durationSeconds: 1800,
                entry: ManualConsoleEntry(totalDistanceMeters: 5000, averageInclinePercent: incline,
                                          isConfirmedConstantWorkload: true, enteredAt: now)
            )
            id = session.id
            #expect(app.analysis(for: session.id)?.flatEquivalent.value?.averageInclinePercent == incline)
        }
        try await app.deleteAllRealSessions()
        #expect(app.analysisBySessionID.isEmpty)
        #expect(app.runningStats.totalRuns == 0)
    }

    @Test func indoorVO2KeepsOneSyncIdentifierAcrossUpgradeAndReimport() {
        let workout = UUID()
        let original = UUID()
        let now = Date()
        func sample(_ localID: UUID) -> IndoorVO2HealthSample {
            IndoorVO2HealthSample(sessionID: workout, localSessionID: localID, startDate: now,
                                  endDate: now, vo2MaxMLKgMin: 42.4)
        }
        var aliases: [String: String] = [:]
        let legacy = [original.uuidString: 42.3]
        let current = [workout.uuidString: 42.4]
        let first = sample(original)
        let reimport = sample(UUID())
        #expect(first.syncKey(savedValues: [:], legacyKeys: &aliases) == workout.uuidString)
        #expect(first.syncKey(savedValues: legacy, legacyKeys: &aliases) == original.uuidString)
        #expect(reimport.syncKey(savedValues: legacy, legacyKeys: &aliases) == original.uuidString)
        let both = current.merging(legacy) { value, _ in value }
        #expect(first.syncKey(savedValues: both, legacyKeys: &aliases) == workout.uuidString)
        #expect(reimport.syncKey(savedValues: current, legacyKeys: &aliases) == workout.uuidString)
    }

    @MainActor
    @Test func writesOnlyEnabledRealRunsAndRetriesOnForeground() async throws {
        let now = Date()
        let start = now.addingTimeInterval(-1800)
        let workout = HealthKitWorkoutRecord(
            startDate: start, endDate: now, indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 4800,
            heartRateSamples: stride(from: 0.0, through: 1800, by: 5).map {
                HeartRateSample(timestamp: start.addingTimeInterval($0), bpm: 150)
            }
        )
        let session = MatchedRunSession(healthKitWorkout: workout)
        var ambiguous = workout
        ambiguous.id = UUID()
        ambiguous.indoorClassification = .ambiguousNeedsReview
        let pending = MatchedRunSession(healthKitWorkout: ambiguous)
        let store = MockSessionStore(sessions: [session, pending])
        try await store.savePreferences(AppPreferences(syncIndoorVO2ToHealth: false,
                                                       profile: UserPhysiologyProfile(ageYears: 30)))
        let health = RecordingHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        await app.syncIfStale()
        #expect(await health.anchors.isEmpty)
        await app.requestHealthAccessAndSync()
        #expect(await health.writes.isEmpty)

        await app.updateSyncIndoorVO2ToHealth(true)
        #expect(app.effectiveVO2Max(for: pending.id).isAvailable)
        #expect(await health.writes.first?.first?.localSessionID == session.id)
        #expect(await health.writes.first?.map(\.sessionID) == [workout.id])
        await app.syncIfStale()
        #expect(await health.writes.count == 2)
        #expect(await health.anchors.count == 1)
        await app.syncIfStale(minimumInterval: 0)
        await app.syncHealthKit(forceFullRefresh: true)
        #expect(await health.anchors == [nil, Data([1]), nil])
        #expect(await health.writes.count == 4)

        await app.updateProfile(UserPhysiologyProfile(ageYears: 50))
        let writes = await health.writes
        #expect(writes.count == 5)
        #expect(writes.last?.first?.vo2MaxMLKgMin != writes.first?.first?.vo2MaxMLKgMin)
        await app.toggleDemoMode(true)
        await app.syncIfStale(minimumInterval: 0)
        await app.syncHealthKit()
        #expect(await health.writes.count == 5)
        #expect(await health.anchors.count == 4)
        #expect(await health.writes.allSatisfy { $0.map(\.sessionID) == [workout.id] })
    }
}

private actor RecordingHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable = true
    private(set) var writes: [[IndoorVO2HealthSample]] = []
    private(set) var anchors: [Data?] = []

    func requestReadAuthorization() async throws -> HealthAuthorizationState { .requested }
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        anchors.append(anchorData)
        return HealthSyncDelta(newAnchorData: Data([1]))
    }
    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async { writes.append(samples) }
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] { [] }
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] { [] }
    func startObservingWorkouts(onChange: @escaping @Sendable () -> Void) async {}
    func stopObservingWorkouts() async {}
}
