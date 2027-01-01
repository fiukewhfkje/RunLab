import Foundation
import Testing
@testable import RunLabCore

@Suite("Manual workout Health export")
struct ManualWorkoutExportTests {
    private let fixedNow = Date(timeIntervalSince1970: 1_767_000_000)

    private func makeEntry(
        distanceMeters: Double = 5000,
        inclinePercent: Double? = 1.5
    ) -> ManualConsoleEntry {
        ManualConsoleEntry(
            totalDistanceMeters: distanceMeters,
            averageInclinePercent: inclinePercent,
            isConfirmedConstantWorkload: true,
            machineLabel: "Manual Treadmill",
            enteredAt: fixedNow
        )
    }

    @MainActor
    @Test func outdoorManualWalkStaysOutdoorAfterReload() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        var entry = makeEntry(inclinePercent: nil)
        entry.isOutdoor = true
        let walk = try await app.saveManualConsoleEntry(
            title: "", startDate: fixedNow, durationSeconds: 3600, entry: entry, activity: .walking
        )
        let copy = try JSONDecoder().decode(MatchedRunSession.self, from: JSONEncoder().encode(walk))
        #expect(await health.savedWorkouts.count == 1)
        #expect(copy.displayTitle == "Outdoor Walk")
        #expect(!copy.isIndoorFootWorkout)
        #expect(app.unmatchedTreadmillSessions.isEmpty)
    }

    @MainActor
    @Test func manualWorkoutIsExportedOnlyOnceAcrossRelaunch() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        let run = try await app.saveManualConsoleEntry(
            title: "", startDate: fixedNow, durationSeconds: 1800, entry: makeEntry()
        )
        let reopened = RunLabAppStore(store: store, healthService: health)
        await reopened.bootstrap()
        #expect(run.exportedWorkoutID != nil)
        #expect(reopened.session(byID: run.id)?.exportedWorkoutID == run.exportedWorkoutID)
        #expect(await health.savedWorkouts.count == 1)
    }

    @MainActor
    @Test func manualEntryWithExportSavesAndRecordsExportedWorkoutID() async throws {
        let expectedWorkoutID = UUID()
        let store = MockSessionStore()
        let health = ManualExportHealthService(exportedWorkoutIDs: [expectedWorkoutID])
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let start = fixedNow.addingTimeInterval(-1800)
        let entry = makeEntry(distanceMeters: 5000, inclinePercent: 2.0)
        let saved = try await app.saveManualConsoleEntry(
            title: "Exported Manual Run",
            startDate: start,
            durationSeconds: 1800,
            entry: entry
        )

        #expect(saved.exportedWorkoutID == expectedWorkoutID)
        #expect(saved.isManualOnly)
        #expect(app.session(byID: saved.id)?.exportedWorkoutID == expectedWorkoutID)

        let persisted = try #require(try await store.loadAllSessions().first { $0.id == saved.id })
        #expect(persisted.exportedWorkoutID == expectedWorkoutID)

        let exported = await health.savedWorkouts
        #expect(exported.count == 1)
        let exportedSession = try #require(exported.first)
        #expect(exportedSession.id == saved.id)
        #expect(exportedSession.startDate == start)
        #expect(exportedSession.activeDurationSeconds == 1800)
        #expect(exportedSession.activity == .running)
        #expect(exportedSession.treadmillSession?.manualEntry == entry)

        let encoded = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(MatchedRunSession.self, from: encoded)
        #expect(decoded.exportedWorkoutID == expectedWorkoutID)
    }

    @MainActor
    @Test func linkFailureReportsBothSavesWithoutRetryingExport() async throws {
        let store = MockSessionStore()
        await store.rejectHealthLinks()
        let health = ManualExportHealthService(exportedWorkoutIDs: [UUID()])
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        do {
            _ = try await app.saveManualConsoleEntry(title: "Run", startDate: fixedNow, durationSeconds: 1800, entry: makeEntry())
            Issue.record("Expected a link error")
        } catch ManualSaveError.healthLinkNotSaved {}
        #expect(await health.savedWorkouts.count == 1)
        let sessions = try await store.loadAllSessions()
        #expect(sessions.count == 1)
        #expect(sessions.first?.exportedWorkoutID == nil)
    }

    @MainActor
    @Test func failedExportKeepsLocalSessionWithNilExportedID() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService(saveError: LocalStoreError.writeFailed("Health write denied"))
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let saved = try await app.saveManualConsoleEntry(
            title: "Failed Export Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry()
        )

        #expect(saved.exportedWorkoutID == nil)
        #expect(saved.isManualOnly)
        #expect(app.realSessions.count == 1)
        #expect(app.session(byID: saved.id)?.exportedWorkoutID == nil)
        #expect(await health.savedWorkouts.count == 1)

        let persisted = try await store.loadAllSessions()
        #expect(persisted.count == 1)
        #expect(persisted.first?.id == saved.id)
        #expect(persisted.first?.exportedWorkoutID == nil)
    }

    @MainActor
    @Test func localEditPreservesLinkAndFailedHealthDeleteCanRetry() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health)
        await app.bootstrap()
        let saved = try await app.saveManualConsoleEntry(
            title: "", startDate: fixedNow, durationSeconds: 1800, entry: makeEntry()
        )
        let link = try #require(saved.exportedWorkoutID)
        #expect(app.unmatchedTreadmillSessions.isEmpty)
        var entry = makeEntry(distanceMeters: 4550, inclinePercent: nil)
        entry.isOutdoor = true
        let edit = try await app.saveManualConsoleEntry(
            forSessionID: saved.id, title: "", startDate: fixedNow, durationSeconds: 2400,
            entry: entry
        )
        #expect(edit.endDate == saved.endDate)
        #expect(edit.startDate == saved.endDate.addingTimeInterval(-2400))
        #expect(edit.exportedWorkoutID == link)
        #expect(edit.displayTitle == "Outdoor Run")
        #expect(await health.savedWorkouts.count == 1)
        await health.denyNextDelete()
        do {
            try await app.deleteSession(id: saved.id, alsoDeleteFromHealth: true)
            Issue.record("Deleting from both stores should surface the Health failure.")
        } catch LocalStoreError.writeFailed {}
        #expect(app.session(byID: saved.id)?.exportedWorkoutID == link)
        #expect(try await store.loadAllSessions().count == 1)
        try await app.deleteSession(id: saved.id, alsoDeleteFromHealth: true)
        #expect(await health.deletedWorkoutIDs == [link])
        #expect(try await store.loadAllSessions().isEmpty)
    }

    @MainActor
    @Test func deleteSessionDefaultsToLocalOnlyWithoutDeletingFromHealth() async throws {
        let firstID = UUID()
        let secondID = UUID()
        let store = MockSessionStore()
        let health = ManualExportHealthService(exportedWorkoutIDs: [firstID, secondID])
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let first = try await app.saveManualConsoleEntry(
            title: "First Exported Run",
            startDate: fixedNow.addingTimeInterval(-3600),
            durationSeconds: 1800,
            entry: makeEntry()
        )
        let second = try await app.saveManualConsoleEntry(
            title: "Second Exported Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry()
        )

        try await app.deleteSession(id: first.id)
        #expect(app.session(byID: first.id) == nil)
        #expect(await health.deletedWorkoutIDs.isEmpty)

        try await app.deleteSession(id: second.id, alsoDeleteFromHealth: false)
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(await health.deletedWorkoutIDs.isEmpty)
    }

    @MainActor
    @Test func deleteSessionWithAlsoDeleteFromHealthDeletesBoth() async throws {
        let exportedID = UUID()
        let store = MockSessionStore()
        let health = ManualExportHealthService(exportedWorkoutIDs: [exportedID])
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let saved = try await app.saveManualConsoleEntry(
            title: "Delete Both Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry()
        )
        #expect(saved.exportedWorkoutID == exportedID)

        try await app.deleteSession(id: saved.id, alsoDeleteFromHealth: true)
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(await health.deletedWorkoutIDs == [exportedID])
    }

    @MainActor
    @Test func deletingLocalOnlyManualEntryWithAlsoDeleteFromHealthSkipsHealthDelete() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService(saveError: LocalStoreError.writeFailed("Denied"))
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let saved = try await app.saveManualConsoleEntry(
            title: "Local Only Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry()
        )

        try await app.deleteSession(id: saved.id, alsoDeleteFromHealth: true)
        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(await health.deletedWorkoutIDs.isEmpty)
    }

    @MainActor
    @Test func exportedManualRunCountsForVolumeButNotPersonalRecords() async throws {
        let watchStart = fixedNow.addingTimeInterval(-7200)
        let watchWorkout = HealthKitWorkoutRecord(
            startDate: watchStart,
            endDate: watchStart.addingTimeInterval(1800),
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 5000
        )
        let watchSession = MatchedRunSession(title: "Watch Run", healthKitWorkout: watchWorkout)

        let exportedID = UUID()
        let store = MockSessionStore(sessions: [watchSession])
        let health = ManualExportHealthService(exportedWorkoutIDs: [exportedID])
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let exportedManual = try await app.saveManualConsoleEntry(
            title: "Fast Exported Manual Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry(distanceMeters: 12000, inclinePercent: 2.0)
        )

        #expect(exportedManual.exportedWorkoutID == exportedID)
        #expect(exportedManual.isManualOnly)
        #expect(RecordsAndStatsEngine.personalRecords(sessions: [exportedManual]).isEmpty)

        #expect(app.runningStats.totalRuns == 2)
        #expect(app.runningStats.totalDistanceMeters == 17000)
        #expect(!app.runningStats.personalRecords.isEmpty)
        #expect(app.runningStats.personalRecords.allSatisfy { $0.sessionID == watchSession.id })
        let longest = try #require(app.runningStats.personalRecords.first { $0.category == .longestDistance })
        #expect(longest.value == 5000)
    }

    @MainActor
    @Test func manualEntryValidationRejectsInvalidInputsWithoutWriting() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let invalidCases: [(start: Date, duration: TimeInterval, entry: ManualConsoleEntry)] = [
            (fixedNow, 1800, makeEntry(distanceMeters: 0)),
            (fixedNow, 1800, makeEntry(distanceMeters: -500)),
            (fixedNow, 1800, makeEntry(distanceMeters: .nan)),
            (fixedNow, 30, makeEntry()),
            (fixedNow, 0, makeEntry()),
            (fixedNow, 604801, makeEntry()),
            (fixedNow, .infinity, makeEntry()),
            (fixedNow, 1800, makeEntry(inclinePercent: -16)),
            (fixedNow, 1800, makeEntry(inclinePercent: 31)),
            (fixedNow, 1800, makeEntry(inclinePercent: .nan)),
            (fixedNow, 1800, ManualConsoleEntry(totalDistanceMeters: 5000, constantSpeedMetersPerSecond: 0)),
            (fixedNow, 1800, ManualConsoleEntry(totalDistanceMeters: 5000, constantSpeedMetersPerSecond: .nan)),
        ]

        for invalid in invalidCases {
            await #expect(throws: LocalStoreError.self) {
                _ = try await app.saveManualConsoleEntry(
                    title: "Invalid",
                    startDate: invalid.start,
                    durationSeconds: invalid.duration,
                    entry: invalid.entry
                )
            }
        }

        #expect(app.realSessions.isEmpty)
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(await health.savedWorkouts.isEmpty)
    }

    @MainActor
    @Test func deniedManualExportRetriesAndUpdatesMatchabilityIdempotently() async throws {
        let exportedID = UUID()
        let store = MockSessionStore()
        let health = ManualExportHealthService(
            exportedWorkoutIDs: [exportedID],
            saveError: ManualHealthWriteError.permissionDenied
        )
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let watchStart = fixedNow.addingTimeInterval(-1800)
        let watch = MatchedRunSession(
            healthKitWorkout: HealthKitWorkoutRecord(
                startDate: watchStart,
                endDate: fixedNow,
                indoorClassification: .confirmedIndoor,
                watchTotalDistanceMeters: 4900
            )
        )
        try await store.saveSession(watch)
        await app.bootstrap()

        let saved = try await app.saveManualConsoleEntry(
            title: "Retry Run",
            startDate: watchStart,
            durationSeconds: 1800,
            entry: makeEntry()
        )
        #expect(saved.exportedWorkoutID == nil)
        #expect(app.statusNotice?.message == "Saved in RunLab only.")
        #expect(app.statusNotice?.detail == ManualHealthWriteError.permissionDenied.errorDescription)
        #expect(app.hasMatchCandidates(for: saved.id))

        await #expect(throws: ManualHealthWriteError.permissionDenied) {
            _ = try await app.retryManualWorkoutHealthExport(sessionID: saved.id)
        }
        #expect(app.session(byID: saved.id)?.exportedWorkoutID == nil)

        await health.setSaveError(nil)
        let linked = try await app.retryManualWorkoutHealthExport(sessionID: saved.id)
        #expect(linked.exportedWorkoutID == exportedID)
        #expect(app.session(byID: saved.id)?.exportedWorkoutID == exportedID)
        #expect(app.statusNotice == nil)
        #expect(!app.hasMatchCandidates(for: saved.id))
        #expect(app.unmatchedTreadmillSessions.isEmpty)
        #expect(try await store.loadAllSessions().first(where: { $0.id == saved.id })?.exportedWorkoutID == exportedID)

        let secondRetry = try await app.retryManualWorkoutHealthExport(sessionID: saved.id)
        #expect(secondRetry.exportedWorkoutID == exportedID)
        #expect(await health.savedWorkouts.count == 3)
    }

    @MainActor
    @Test func editTrimsTitleAndWalkDefaultsMachineLabel() async throws {
        let store = MockSessionStore()
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        let walk = try await app.saveManualConsoleEntry(
            title: "  Morning Walk  ",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: ManualConsoleEntry(totalDistanceMeters: 2500),
            activity: .walking
        )
        #expect(walk.title == "Morning Walk")
        #expect(walk.treadmillSession?.machineLabel == "Manual Walk")

        let edited = try await app.saveManualConsoleEntry(
            forSessionID: walk.id,
            title: "  Edited Walk  ",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: ManualConsoleEntry(totalDistanceMeters: 2600),
            activity: .walking
        )
        #expect(edited.title == "Edited Walk")
        #expect(!app.hasMatchCandidates(for: walk.id))
    }

    @MainActor
    @Test func readAuthorizationUnavailableSetsWarningAndCoalescesRequests() async throws {
        let store = MockSessionStore()
        let unavailableHealth = ManualExportHealthService(readAuthResult: .notAvailableOnDevice)
        let app = RunLabAppStore(store: store, healthService: unavailableHealth, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()
        await app.requestHealthAccessAndSync()
        #expect(app.healthAuthState == .notAvailableOnDevice)
        #expect(app.statusNotice?.tone == .warning)
        #expect(app.statusNotice?.message == "Apple Health is unavailable on this device.")

        let slowHealth = ManualExportHealthService(readAuthDelayMilliseconds: 50)
        let app2 = RunLabAppStore(store: MockSessionStore(), healthService: slowHealth, nowProvider: { [fixedNow] in fixedNow })
        await app2.bootstrap()
        app2.deferHealthRead()
        await app2.syncHealthKit()
        #expect(app2.lastHealthSyncAt == nil)
        #expect(app2.healthAuthState == .notRequested)
        async let first: Void = app2.requestHealthAccessAndSync()
        async let second: Void = app2.requestHealthAccessAndSync()
        _ = await (first, second)
        #expect(await slowHealth.readAuthRequestCount == 1)
        #expect(!app2.healthReadDeferred)
        #expect(app2.lastHealthSyncAt != nil)
    }

    @MainActor
    @Test func concurrentHealthReloadDoesNotDropOrUnlinkNewManualExport() async throws {
        let exportedID = UUID()
        let store = StagedLoadSessionStore()
        let health = ManualExportHealthService(exportedWorkoutIDs: [exportedID])
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        await store.pauseLoad(onCall: 2)
        let syncTask = Task {
            await app.syncHealthKit()
        }
        await store.waitForPausedLoad()

        let saved = try await app.saveManualConsoleEntry(
            title: "Concurrent Export Run",
            startDate: fixedNow.addingTimeInterval(-1800),
            durationSeconds: 1800,
            entry: makeEntry()
        )
        #expect(saved.exportedWorkoutID == exportedID)

        await store.resumePausedLoad()
        await syncTask.value

        #expect(app.session(byID: saved.id)?.exportedWorkoutID == exportedID)
        #expect(app.realSessions.count == 1)
        #expect(await health.savedWorkouts.count == 1)
    }

    @MainActor
    @Test func retryManualWorkoutHealthExportRejectsInvalidPersistedWorkout() async throws {
        let invalidStart = fixedNow
        let invalidRecord = TreadmillSessionRecord(
            startDate: invalidStart,
            endDate: invalidStart,
            captureMode: .manualConsole,
            manualEntry: makeEntry(distanceMeters: 5000)
        )
        let invalidSession = MatchedRunSession(
            title: "Invalid Persisted Manual",
            treadmillSession: invalidRecord
        )
        let store = MockSessionStore(sessions: [invalidSession])
        let health = ManualExportHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await app.bootstrap()

        await #expect(throws: ManualHealthWriteError.invalidWorkout) {
            _ = try await app.retryManualWorkoutHealthExport(sessionID: invalidSession.id)
        }
        #expect(await health.savedWorkouts.isEmpty)
        #expect(app.session(byID: invalidSession.id)?.exportedWorkoutID == nil)
    }
}

private actor StagedLoadSessionStore: SessionStoreProtocol {
    private var sessions: [UUID: MatchedRunSession] = [:]
    private var preferences = AppPreferences()
    private var anchor: Data?
    private var hiddenIDs: Set<UUID> = []
    private var vo2Samples: [OutdoorVO2MaxSample] = []
    private var pauseOnLoadCall: Int?
    private var loadCallCount = 0
    private var hasPausedOnce = false
    private var loadPausedWaiters: [CheckedContinuation<Void, Never>] = []
    private var resumeWaiter: CheckedContinuation<Void, Never>?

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

private actor ManualExportHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable = true
    private var exportedWorkoutIDs: [UUID]
    private var rejectNextDelete = false
    private var saveError: (any Error)?
    private let readAuthResult: HealthAuthorizationState
    private let readAuthDelayMilliseconds: Int
    private(set) var readAuthRequestCount = 0
    private(set) var savedWorkouts: [MatchedRunSession] = []
    private(set) var deletedWorkoutIDs: [UUID] = []

    init(
        exportedWorkoutIDs: [UUID] = [],
        saveError: (any Error)? = nil,
        readAuthResult: HealthAuthorizationState = .requested,
        readAuthDelayMilliseconds: Int = 0
    ) {
        self.exportedWorkoutIDs = exportedWorkoutIDs
        self.saveError = saveError
        self.readAuthResult = readAuthResult
        self.readAuthDelayMilliseconds = readAuthDelayMilliseconds
    }

    func setSaveError(_ error: (any Error)?) {
        saveError = error
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState {
        readAuthRequestCount += 1
        if readAuthDelayMilliseconds > 0 {
            try? await Task.sleep(for: .milliseconds(readAuthDelayMilliseconds))
        }
        return readAuthResult
    }
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta { HealthSyncDelta() }
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] { [] }
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] { [] }

    func saveManualWorkout(_ session: MatchedRunSession) async throws -> UUID {
        savedWorkouts.append(session)
        if let saveError { throw saveError }
        return exportedWorkoutIDs.isEmpty ? UUID() : exportedWorkoutIDs.removeFirst()
    }

    func denyNextDelete() { rejectNextDelete = true }

    func deleteManualWorkout(id: UUID) async throws {
        if rejectNextDelete {
            rejectNextDelete = false
            throw LocalStoreError.writeFailed("Denied")
        }
        deletedWorkoutIDs.append(id)
    }
}
