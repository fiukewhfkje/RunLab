import Foundation
import Testing
@testable import RunLabCore

@Suite("Local deletion and restore for imported workouts")
struct HiddenWorkoutDeletionRestoreTests {
    @Test func reconcileAndPerformSyncSkipHiddenWorkoutsAcrossFullRefresh() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let hiddenWorkout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-1800),
            indoorClassification: .ambiguousNeedsReview
        )
        let visibleWorkout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-1800),
            endDate: now,
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 3000
        )
        let delta = HealthSyncDelta(
            addedOrUpdatedWorkouts: [hiddenWorkout, visibleWorkout],
            newAnchorData: Data([9])
        )

        let reconciled = HealthSyncCoordinator.reconcile(
            existingSessions: [],
            delta: delta,
            hiddenWorkoutIDs: [hiddenWorkout.id],
            now: now
        )
        #expect(reconciled.sessions.compactMap { $0.healthKitWorkout?.id } == [visibleWorkout.id])
        #expect(reconciled.ambiguousWorkoutIDs.isEmpty)
        #expect(reconciled.workoutIDsNeedingSampleRefresh == [visibleWorkout.id])
        #expect(reconciled.notices.allSatisfy { $0.workoutID != hiddenWorkout.id })

        let store = MockSessionStore(hiddenHealthKitWorkoutIDs: [hiddenWorkout.id])
        let health = MockHealthKitService(delta: delta)
        _ = try await HealthSyncCoordinator.performSync(
            healthService: health,
            store: store,
            forceFullRefresh: true,
            now: now
        )
        let saved = try await store.loadAllSessions()
        #expect(saved.compactMap { $0.healthKitWorkout?.id } == [visibleWorkout.id])
        #expect(try await store.loadHealthKitAnchor() == Data([9]))
    }

    @Test func performSyncSkipsWorkoutHiddenConcurrentlyDuringRefreshAndSave() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let workout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-1800),
            heartRateSamples: []
        )
        var refreshed = workout
        refreshed.heartRateSamples = [HeartRateSample(timestamp: now.addingTimeInterval(-3000), bpm: 145)]
        let store = MockSessionStore(sessions: [.init(healthKitWorkout: workout)])
        let health = HookedHealthService(
            delta: HealthSyncDelta(newAnchorData: Data([2])),
            refreshedWorkouts: [refreshed]
        ) {
            try? await store.saveHiddenHealthKitWorkoutIDs([workout.id])
            try? await store.deleteAllRealSessions()
        }

        let summary = try await HealthSyncCoordinator.performSync(
            healthService: health,
            store: store,
            now: now
        )
        #expect(summary.refreshedWorkoutCount == 0)
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [workout.id])

        // Also guard against a hide that happens between reconcile and saveSession.
        let firstWorkout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-2400),
            endDate: now.addingTimeInterval(-1800)
        )
        let secondWorkout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-1200),
            endDate: now
        )
        let secondStore = MockSessionStore()
        await secondStore.onSave {
            try? await secondStore.saveHiddenHealthKitWorkoutIDs([secondWorkout.id])
        }
        let secondHealth = HookedHealthService(
            delta: HealthSyncDelta(
                addedOrUpdatedWorkouts: [firstWorkout, secondWorkout],
                newAnchorData: Data([3])
            )
        )
        _ = try await HealthSyncCoordinator.performSync(
            healthService: secondHealth,
            store: secondStore,
            now: now
        )
        let remainingIDs = try await secondStore.loadAllSessions().compactMap { $0.healthKitWorkout?.id }
        #expect(remainingIDs == [firstWorkout.id])
    }

    @Test func performSyncSkipsUnlinkedMatchedSessionHiddenConcurrently() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let start = now.addingTimeInterval(-1800)
        let workout = HealthKitWorkoutRecord(startDate: start, endDate: now)
        let treadmill = TreadmillSessionRecord(startDate: start, endDate: now, captureMode: .ftmsLive)
        let matched = MatchedRunSession(healthKitWorkout: workout, treadmillSession: treadmill)
        let sibling = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-3600),
            endDate: start,
            heartRateSamples: []
        )
        let store = MockSessionStore(sessions: [matched, .init(healthKitWorkout: sibling)])
        let health = HookedHealthService(
            delta: HealthSyncDelta(
                deletedWorkoutIDs: [workout.id],
                newAnchorData: Data([4])
            )
        ) {
            try? await store.saveHiddenHealthKitWorkoutIDs([workout.id])
            try? await store.deleteSession(id: matched.id)
        }
        _ = try await HealthSyncCoordinator.performSync(
            healthService: health,
            store: store,
            now: now
        )
        let saved = try await store.loadAllSessions()
        #expect(!saved.contains { $0.id == matched.id })
        #expect(saved.contains { $0.healthKitWorkout?.id == sibling.id })
    }

    @MainActor
    @Test func deletePersistsHiddenIDsAndRestoreReimportsWithoutHealthWrites() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let start = now.addingTimeInterval(-1800)
        let workout = HealthKitWorkoutRecord(
            startDate: start,
            endDate: now,
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 4800,
            heartRateSamples: stride(from: 0.0, through: 1800.0, by: 5.0).map {
                HeartRateSample(timestamp: start.addingTimeInterval($0), bpm: 150)
            }
        )
        let store = MockSessionStore()
        try await store.savePreferences(AppPreferences(
            profile: UserPhysiologyProfile(ageYears: 30)
        ))
        let health = HookedHealthService(
            delta: HealthSyncDelta(addedOrUpdatedWorkouts: [workout], newAnchorData: Data([1]))
        )
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        await app.syncHealthKit()
        let importedID = try #require(app.realSessions.first?.id)

        try await app.deleteSession(id: importedID)
        #expect(app.realSessions.isEmpty)
        #expect(app.hiddenHealthKitWorkoutCount == 1)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [workout.id])

        // Reimport including full refresh keeps deleted workout hidden.
        await app.syncHealthKit()
        await app.syncHealthKit(forceFullRefresh: true)
        #expect(app.realSessions.isEmpty)
        #expect(app.hiddenHealthKitWorkoutCount == 1)

        // Explicit restore clears hidden IDs and reimports via full refresh.
        let fullRefreshesBeforeRestore = await health.fullRefreshCount
        try await app.restoreHiddenHealthKitWorkouts()
        #expect(app.hiddenHealthKitWorkoutCount == 0)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs().isEmpty)
        #expect(app.realSessions.compactMap { $0.healthKitWorkout?.id } == [workout.id])
        #expect(await health.fullRefreshCount == fullRefreshesBeforeRestore + 1)
    }

    @Test func emptyRefreshPreservesConcurrentMatchAndNotes() async throws {
        let now = Date()
        let start = now.addingTimeInterval(-600)
        let watch = HealthKitWorkoutRecord(startDate: start, endDate: now)
        let sibling = HealthKitWorkoutRecord(startDate: now.addingTimeInterval(-1800), endDate: start)
        let session = MatchedRunSession(healthKitWorkout: watch)
        let store = MockSessionStore(sessions: [session, .init(healthKitWorkout: sibling)])
        let health = HookedHealthService(delta: .init(addedOrUpdatedWorkouts: [watch])) {
            var edited = session
            edited.notes = "Changed during refresh"
            edited.treadmillSession = .init(startDate: start, endDate: now, captureMode: .ftmsLive)
            try? await store.saveSession(edited)
        }
        _ = try await HealthSyncCoordinator.performSync(healthService: health, store: store, now: now)
        let result = try await store.loadAllSessions().first { $0.id == session.id }
        #expect(result?.notes == "Changed during refresh")
        #expect(result?.treadmillSession != nil)
    }

    @MainActor
    @Test func reloadFiltersHiddenFilesAndPartialRestoreKeepsMissingIDs() async throws {
        let now = Date()
        let watch = HealthKitWorkoutRecord(startDate: now.addingTimeInterval(-600), endDate: now)
        let missing = UUID()
        let store = MockSessionStore(sessions: [.init(healthKitWorkout: watch)],
                                     hiddenHealthKitWorkoutIDs: [watch.id, missing])
        let health = HookedHealthService(delta: .init(addedOrUpdatedWorkouts: [watch]))
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        #expect(app.realSessions.isEmpty)
        await #expect(throws: LocalStoreError.self) {
            try await app.restoreHiddenHealthKitWorkouts()
        }
        #expect(app.realSessions.compactMap { $0.healthKitWorkout?.id } == [watch.id])
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [missing])
        #expect(app.hiddenHealthKitWorkoutCount == 1)
    }

    @MainActor
    @Test func restoreFailureRollsBackWithoutClobberingConcurrentHides() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let hiddenID = UUID()
        let concurrentWorkout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-1800),
            endDate: now
        )
        let store = MockSessionStore(
            sessions: [.init(healthKitWorkout: concurrentWorkout)],
            hiddenHealthKitWorkoutIDs: [hiddenID]
        )
        let health = HookedHealthService(delta: HealthSyncDelta())
        await health.setShouldFailFetch(true)
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        let concurrentSessionID = try #require(app.realSessions.first?.id)

        await health.setOnFetch {
            try? await app.deleteSession(id: concurrentSessionID)
        }

        await #expect(throws: LocalStoreError.self) {
            try await app.restoreHiddenHealthKitWorkouts()
        }
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [hiddenID, concurrentWorkout.id])
        #expect(app.hiddenHealthKitWorkoutCount == 2)
    }

    @MainActor
    @Test func deleteAllAndInternalMatchCleanupHandleHiddenIDsSeparately() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let start = now.addingTimeInterval(-1800)
        let walk = HealthKitWorkoutRecord(startDate: start, endDate: now, watchTotalDistanceMeters: 3000)
        let diskOnly = HealthKitWorkoutRecord(startDate: start.addingTimeInterval(-3600), endDate: start.addingTimeInterval(-1800))
        let previouslyHiddenID = UUID()

        let store = MockSessionStore(hiddenHealthKitWorkoutIDs: [previouslyHiddenID])
        let health = HookedHealthService(
            delta: HealthSyncDelta(addedOrUpdatedWorkouts: [walk])
        )
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        await app.syncHealthKit()
        let belt = try await app.saveRecordedTreadmillSession(
            TreadmillSessionRecord(startDate: start, endDate: now, captureMode: .ftmsLive, totalDistanceMeters: 3050)
        )
        let watchID = try #require(app.realSessions.first { $0.healthKitWorkout?.id == walk.id }?.id)
        _ = try await app.confirmSessionMatch(workoutSessionID: watchID, treadmillSessionID: belt.id)
        // Internal cleanup of the redundant treadmill wrapper must not hide any workout ID.
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [previouslyHiddenID])

        // Save a disk-only imported session that isn't loaded into realSessions yet.
        try await store.saveSession(MatchedRunSession(healthKitWorkout: diskOnly))
        try await app.deleteAllRealSessions()

        let expectedHidden: Set<UUID> = [previouslyHiddenID, walk.id, diskOnly.id]
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == expectedHidden)
        #expect(app.hiddenHealthKitWorkoutCount == 3)

        await app.syncHealthKit(forceFullRefresh: true)
        #expect(app.realSessions.isEmpty)
    }

    @MainActor
    @Test func concurrentDeletesSerializeHiddenIDUpdates() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let workouts: [HealthKitWorkoutRecord] = (0..<5).map { index in
            let end = now.addingTimeInterval(-3600.0 * Double(index))
            return HealthKitWorkoutRecord(startDate: end.addingTimeInterval(-1800), endDate: end)
        }
        let sessions = workouts.map { MatchedRunSession(healthKitWorkout: $0) }
        let store = MockSessionStore(sessions: sessions)
        let app = RunLabAppStore(store: store, healthService: HookedHealthService(delta: HealthSyncDelta()), nowProvider: { now })
        await app.bootstrap()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for session in sessions {
                group.addTask {
                    try await app.deleteSession(id: session.id)
                }
            }
            try await group.waitForAll()
        }

        let expected = Set(workouts.map(\.id))
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == expected)
        #expect(app.hiddenHealthKitWorkoutCount == expected.count)
    }

    @MainActor
    @Test func restoreRefusesWhileHealthReadIsDeferredWithoutClearingHiddenIDs() async throws {
        let hiddenID = UUID()
        let store = MockSessionStore(hiddenHealthKitWorkoutIDs: [hiddenID])
        let health = HookedHealthService(delta: HealthSyncDelta())
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        app.deferHealthRead()

        await #expect(throws: LocalStoreError.self) {
            try await app.restoreHiddenHealthKitWorkouts()
        }
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [hiddenID])
        #expect(app.hiddenHealthKitWorkoutCount == 1)
    }

    @MainActor
    @Test func failedDeletePreservesPreexistingHiddenIDAndReloadsVisibleSession() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let workout = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-1800),
            endDate: now
        )
        let session = MatchedRunSession(healthKitWorkout: workout)
        let preHiddenID = UUID()
        let store = DeleteRollbackTestStore(
            sessions: [session],
            hiddenIDs: [preHiddenID]
        )
        let app = RunLabAppStore(
            store: store,
            healthService: HookedHealthService(delta: HealthSyncDelta()),
            nowProvider: { now }
        )
        await app.bootstrap()
        // Simulate workout.id already being hidden before deleteSession runs.
        await store.addHiddenID(workout.id)
        await store.setFailNextDelete(true)

        await #expect(throws: LocalStoreError.self) {
            try await app.deleteSession(id: session.id)
        }
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [preHiddenID, workout.id])
        #expect(app.hiddenHealthKitWorkoutCount == 2)
    }

    @MainActor
    @Test func concurrentHealthReloadDoesNotResurrectDeletedManualSession() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let manual = MatchedRunSession(
            title: "Manual Run",
            treadmillSession: TreadmillSessionRecord(
                startDate: now.addingTimeInterval(-1800),
                endDate: now,
                captureMode: .manualConsole,
                manualEntry: ManualConsoleEntry(totalDistanceMeters: 5000, enteredAt: now)
            )
        )
        let store = DeleteRollbackTestStore(sessions: [manual])
        let app = RunLabAppStore(
            store: store,
            healthService: HookedHealthService(delta: HealthSyncDelta()),
            nowProvider: { now }
        )
        await app.bootstrap()

        await store.pauseLoad(onCall: 2)
        let syncTask = Task {
            await app.syncHealthKit()
        }
        await store.waitForPausedLoad()

        try await app.deleteSession(id: manual.id)
        #expect(app.realSessions.isEmpty)

        await store.resumePausedLoad()
        await syncTask.value

        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
    }

    @MainActor
    @Test func saveRecordedTreadmillSessionReturnsRealSessionAcrossDemoToggle() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let record = TreadmillSessionRecord(
            startDate: now.addingTimeInterval(-1200),
            endDate: now,
            captureMode: .ftmsLive,
            totalDistanceMeters: 3000
        )
        let store = MockSessionStore()
        let app = RunLabAppStore(
            store: store,
            healthService: HookedHealthService(delta: HealthSyncDelta()),
            nowProvider: { now }
        )
        await app.bootstrap()
        await store.onSave { [weak app] in
            await app?.toggleDemoMode(true)
        }

        let saved = try await app.saveRecordedTreadmillSession(record)
        #expect(app.isDemoMode)
        #expect(!saved.isDemo)
        #expect(saved.treadmillSession?.id == record.id)
        #expect(app.realSessions.contains { $0.treadmillSession?.id == record.id })
    }
}

private actor DeleteRollbackTestStore: SessionStoreProtocol {
    private var sessions: [UUID: MatchedRunSession] = [:]
    private var preferences = AppPreferences()
    private var anchor: Data?
    private var hiddenIDs: Set<UUID> = []
    private var vo2Samples: [OutdoorVO2MaxSample] = []
    private var failNextDelete = false
    private var pauseOnLoadCall: Int?
    private var loadCallCount = 0
    private var hasPausedOnce = false
    private var loadPausedWaiters: [CheckedContinuation<Void, Never>] = []
    private var resumeWaiter: CheckedContinuation<Void, Never>?

    init(sessions: [MatchedRunSession] = [], hiddenIDs: Set<UUID> = []) {
        for session in sessions { self.sessions[session.id] = session }
        self.hiddenIDs = hiddenIDs
    }

    func setFailNextDelete(_ value: Bool) { failNextDelete = value }
    func addHiddenID(_ id: UUID) { hiddenIDs.insert(id) }
    func pauseLoad(onCall: Int) {
        loadCallCount = 0
        hasPausedOnce = false
        pauseOnLoadCall = onCall
    }

    func waitForPausedLoad() async {
        if hasPausedOnce { return }
        await withCheckedContinuation { loadPausedWaiters.append($0) }
    }

    func resumePausedLoad() {
        resumeWaiter?.resume()
        resumeWaiter = nil
    }

    func loadAllSessions() async throws -> [MatchedRunSession] {
        let snapshot = Array(sessions.values)
        loadCallCount += 1
        if pauseOnLoadCall == loadCallCount {
            pauseOnLoadCall = nil
            hasPausedOnce = true
            for waiter in loadPausedWaiters { waiter.resume() }
            loadPausedWaiters.removeAll()
            await withCheckedContinuation { resumeWaiter = $0 }
        }
        return snapshot
    }

    func saveSession(_ session: MatchedRunSession) async throws {
        sessions[session.id] = session
    }

    func deleteSession(id: UUID) async throws {
        if failNextDelete {
            failNextDelete = false
            throw LocalStoreError.writeFailed("Delete failed")
        }
        sessions.removeValue(forKey: id)
    }

    func deleteAllRealSessions() async throws {
        sessions = sessions.filter { $0.value.isDemo }
    }

    func loadPreferences() async throws -> AppPreferences { preferences }
    func savePreferences(_ preferences: AppPreferences) async throws { self.preferences = preferences }
    func loadHealthKitAnchor() async throws -> Data? { anchor }
    func saveHealthKitAnchor(_ data: Data?) async throws { anchor = data }
    func loadHiddenHealthKitWorkoutIDs() async throws -> Set<UUID> { hiddenIDs }
    func saveHiddenHealthKitWorkoutIDs(_ ids: Set<UUID>) async throws { hiddenIDs = ids }
    func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample] { vo2Samples }
    func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws { vo2Samples = samples }
}

private actor HookedHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable = true
    private let delta: HealthSyncDelta
    private let refreshedWorkouts: [HealthKitWorkoutRecord]
    private var shouldFailFetch = false
    private var onFetch: (@Sendable () async -> Void)?
    private var onRefresh: (@Sendable () async -> Void)?
    private(set) var fullRefreshCount = 0

    init(
        delta: HealthSyncDelta,
        refreshedWorkouts: [HealthKitWorkoutRecord] = [],
        onRefresh: (@Sendable () async -> Void)? = nil
    ) {
        self.delta = delta
        self.refreshedWorkouts = refreshedWorkouts
        self.onRefresh = onRefresh
    }

    func setShouldFailFetch(_ value: Bool) {
        shouldFailFetch = value
    }

    func setOnFetch(_ action: (@Sendable () async -> Void)?) {
        onFetch = action
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState { .requested }

    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: anchorData, forceFullRefresh: false)
    }

    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        if forceFullRefresh { fullRefreshCount += 1 }
        await onFetch?()
        if shouldFailFetch {
            throw LocalStoreError.writeFailed("Simulated HealthKit failure")
        }
        return delta
    }

    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] {
        await onRefresh?()
        let idSet = Set(workoutIDs)
        return refreshedWorkouts.filter { idSet.contains($0.id) }
    }

    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] { [] }
}
