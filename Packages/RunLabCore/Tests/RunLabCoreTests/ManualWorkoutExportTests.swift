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
}

private actor ManualExportHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable = true
    private var exportedWorkoutIDs: [UUID]
    private var rejectNextDelete = false
    private let saveError: (any Error)?
    private(set) var savedWorkouts: [MatchedRunSession] = []
    private(set) var deletedWorkoutIDs: [UUID] = []

    init(
        exportedWorkoutIDs: [UUID] = [],
        saveError: (any Error)? = nil
    ) {
        self.exportedWorkoutIDs = exportedWorkoutIDs
        self.saveError = saveError
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState { .requested }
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
