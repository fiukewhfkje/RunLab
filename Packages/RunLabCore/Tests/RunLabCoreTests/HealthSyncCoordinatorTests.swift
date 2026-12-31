import Foundation
import Testing
@testable import RunLabCore

@Suite("Health sync and Cardio Fitness")
struct HealthSyncCoordinatorTests {
    @Test func olderSparseWorkoutRefreshesAndUsesWorkoutStatistics() {
        let now = Date()
        let start = now.addingTimeInterval(-10 * 86400)
        var watch = HealthKitWorkoutRecord(startDate: start, endDate: start.addingTimeInterval(12630),
            heartRateSamples: [.init(timestamp: start, bpm: 150)], lastSyncedAt: now)
        watch.activity = .other("Elliptical")
        #expect(HealthSyncCoordinator.needsSampleRefresh(watch, now: now))
        watch.didReadHeartRateSeries = true
        watch.workoutAverageHeartRateBPM = 141
        watch.workoutPeakHeartRateBPM = 169
        #expect(!HealthSyncCoordinator.needsSampleRefresh(watch, now: now))
        let analysis = WorkoutAnalyzer.analyze(session: .init(healthKitWorkout: watch))
        #expect(analysis.averageHeartRateBPM == 141)
        #expect(analysis.peakHeartRateBPM == 169)
        #expect(analysis.synchronizedTrace[60].isGap)
        var partial = watch
        partial.workoutAverageHeartRateBPM = nil
        partial.workoutPeakHeartRateBPM = nil
        let result = HealthSyncCoordinator.reconcile(existingSessions: [.init(healthKitWorkout: watch)],
                                                     delta: .init(addedOrUpdatedWorkouts: [partial]))
        #expect(result.sessions.first?.healthKitWorkout?.workoutAverageHeartRateBPM == 141)
        #expect(result.sessions.first?.healthKitWorkout?.workoutPeakHeartRateBPM == 169)
    }

    @Test func mixedHistorySurvivesReplayAndForcedRefreshWithDeletion() async throws {
        let now = Date()
        func workout(_ activity: WorkoutActivity, _ classification: IndoorClassification) -> HealthKitWorkoutRecord {
            var record = HealthKitWorkoutRecord(
                startDate: now.addingTimeInterval(-900), endDate: now, indoorClassification: classification
            )
            record.activity = activity
            return record
        }
        let walk = workout(.walking, .confirmedOutdoor)
        let bike = workout(.cycling, .confirmedIndoor)
        let yoga = workout(.other("Yoga"), .unknown)
        let swim = workout(.swimming, .ambiguousNeedsReview)
        let pending = workout(.walking, .ambiguousNeedsReview)
        let delta = HealthSyncDelta(addedOrUpdatedWorkouts: [walk, bike, yoga, swim, pending], newAnchorData: Data([4]))
        let store = MockSessionStore()
        let health = MockHealthKitService(delta: delta)
        let first = try await HealthSyncCoordinator.performSync(healthService: health, store: store).reconciliation
        #expect(first.sessions.map(\.title) == ["Outdoor Walk", "Indoor Cycle", "Yoga", "Swim", "Walk (Needs Indoor Review)"])
        #expect(first.ambiguousWorkoutIDs == [pending.id])
        #expect(first.notices.filter { $0.kind == .ambiguousIndoorNeedsReview }.map(\.workoutID) == [pending.id])
        let replay = try await HealthSyncCoordinator.performSync(healthService: health, store: store).reconciliation
        #expect(replay.addedSessionIDs.isEmpty)
        #expect(Set(replay.updatedSessionIDs) == Set(first.addedSessionIDs))

        var refreshed = walk
        refreshed.heartRateSamples = [HeartRateSample(timestamp: now, bpm: 110)]
        refreshed.activeKilocalories = 80
        refreshed.totalKilocalories = 95
        refreshed.cardioRecoveryBPM = 22
        let update = MockHealthKitService(
            delta: HealthSyncDelta(deletedWorkoutIDs: [bike.id], newAnchorData: Data([5])),
            refreshedWorkouts: [refreshed]
        )
        let result = try await HealthSyncCoordinator.performSync(healthService: update, store: store, forceFullRefresh: true)
        #expect(await update.lastReceivedAnchor == Data([4]))
        #expect(await update.forcedRefresh)
        #expect(result.refreshedWorkoutCount == 1)
        #expect(try await store.loadHealthKitAnchor() == Data([5]))
        let saved = try await store.loadAllSessions()
        #expect(saved.count == 4)
        #expect(!saved.contains { $0.activity == .cycling })
        #expect(saved.first { $0.activity == .walking && $0.healthKitWorkout?.id == walk.id }?.healthKitWorkout == refreshed)
        let partial = HealthSyncCoordinator.reconcile(existingSessions: saved, delta: .init(addedOrUpdatedWorkouts: [walk]))
        #expect(partial.sessions.first { $0.healthKitWorkout?.id == walk.id }?.healthKitWorkout == refreshed)
    }

    @MainActor
    @Test func latestWorkoutIncludesNonRunsWhileRunningStatsFollowScope() async throws {
        let now = Date()
        let indoor = HealthKitWorkoutRecord(startDate: now.addingTimeInterval(-7200), endDate: now.addingTimeInterval(-6000),
                                            watchTotalDistanceMeters: 2500)
        let outdoor = HealthKitWorkoutRecord(startDate: now.addingTimeInterval(-5400), endDate: now.addingTimeInterval(-4500),
                                             indoorClassification: .confirmedOutdoor, watchTotalDistanceMeters: 5000)
        var lift = HealthKitWorkoutRecord(startDate: now.addingTimeInterval(-1200), endDate: now)
        lift.activity = .other("Strength Training")
        let health = MockHealthKitService(delta: HealthSyncDelta(addedOrUpdatedWorkouts: [outdoor, lift, indoor]))
        let app = RunLabAppStore(store: MockSessionStore(), healthService: health)
        await app.bootstrap()
        await app.syncHealthKit()
        #expect(app.latestSession?.healthKitWorkout?.id == lift.id)
        #expect(app.runScope == .all)
        #expect(app.runningStats.totalRuns == 2)
        #expect(app.runningStats.totalDistanceMeters == 7500)
        app.runScope = .outdoor
        #expect(app.runningStats.totalDistanceMeters == 5000)
        app.runScope = .indoor
        #expect(app.runningStats.totalRuns == 1)
        #expect(app.runningStats.totalDistanceMeters == 2500)
        #expect(app.statusNotice == nil)
    }

    @MainActor
    @Test func backfillsStoredRunsWithoutBridgingMissingDistanceOrPauses() async throws {
        let start = Date().addingTimeInterval(-86400)
        func time(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }
        var watch = HealthKitWorkoutRecord(startDate: start, endDate: time(1500),
            indoorClassification: .confirmedOutdoor, watchTotalDistanceMeters: 5000,
            elevationAscendedMeters: 100, watchDistanceSamples: (0..<50).map {
                QuantityIntervalSample(start: time($0 * 30), end: time(($0 + 1) * 30), value: 100)
            })
        let run = MatchedRunSession(healthKitWorkout: watch)
        watch.id = UUID()
        watch.indoorClassification = .ambiguousNeedsReview
        let pending = MatchedRunSession(healthKitWorkout: watch)
        watch.id = UUID()
        watch.activity = .walking
        let walk = MatchedRunSession(healthKitWorkout: watch)
        let app = RunLabAppStore(store: MockSessionStore(sessions: [run, pending, walk]), healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        #expect(app.runningStats.totalRuns == 2)
        app.runScope = .outdoor
        #expect(app.selectedRuns.map(\.id) == [run.id])
        let records = app.runningStats.personalRecords
        #expect(records.first { $0.category == .fastest5K }?.value == 1500)
        #expect(records.first { $0.category == .greatestElevationGain }?.value == 100)
        #expect(!records.contains { $0.category == .fastestFlatEquivalent5K })
        app.runScope = .indoor
        #expect(app.runningStats.totalRuns == 0)
        watch.activity = .running
        func fastest5K() -> Double? {
            RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: watch)])
                .first { $0.category == .fastest5K }?.value
        }
        watch.pauseIntervals = [.init(start: time(710), end: time(720))]
        watch.activeDurationSeconds -= 10
        // Pause splits continuous intervals, so fallback uses qualifying whole-run active pace (1490s for 5K).
        #expect(fastest5K() == 1490)
        watch.pauseIntervals = []
        watch.activeDurationSeconds += 10
        watch.watchDistanceSamples.remove(at: 20)
        // Missing sample breaks continuity, so fallback uses qualifying whole-run active pace (1500s for 5K).
        #expect(fastest5K() == 1500)
        watch.watchDistanceSamples = [.init(start: start, end: time(1500), value: 5000)]
        // Long coalesced Watch intervals (>60s) now count directly for timed PRs.
        #expect(fastest5K() == 1500)
        #expect(!RecordsAndStatsEngine.personalRecords(sessions: [.init(healthKitWorkout: watch)])
            .contains { $0.category == .fastestFlatEquivalent5K })
    }

    @Test func activityPresentationKeepsIncidentalDistanceOutOfTimedSports() {
        var workout = HealthKitWorkoutRecord(startDate: Date(), endDate: Date(), watchTotalDistanceMeters: 2000)
        workout.activity = .other("Yoga")
        let yoga = MatchedRunSession(healthKitWorkout: workout)
        #expect(yoga.activitySymbol == "figure.yoga")
        #expect(yoga.displayDistance == nil)
        workout.activity = .other("Rowing")
        let row = MatchedRunSession(healthKitWorkout: workout)
        #expect(row.displayDistance?.value == 2000)
        #expect(!RunScope.all.includes(row))
        workout.activity = .cycling
        #expect(MatchedRunSession(healthKitWorkout: workout).activitySymbol == "figure.indoor.cycle")
        #expect(WorkoutActivity.other("New Sport").symbol == "sportscourt")
    }

    @Test func ellipticalNamingNormalizesLegacyAndFutureTitlesWithoutChangingCustomOrOtherActivities() {
        let now = Date()
        func workout(_ activity: WorkoutActivity, _ classification: IndoorClassification) -> HealthKitWorkoutRecord {
            var record = HealthKitWorkoutRecord(
                startDate: now.addingTimeInterval(-1200),
                endDate: now,
                indoorClassification: classification
            )
            record.activity = activity
            return record
        }

        let future = HealthSyncCoordinator.reconcile(
            existingSessions: [],
            delta: HealthSyncDelta(addedOrUpdatedWorkouts: [
                workout(.other("Elliptical"), .confirmedIndoor),
                workout(.other("Elliptical"), .confirmedOutdoor),
                workout(.other("Elliptical"), .ambiguousNeedsReview),
                workout(.other("Elliptical"), .unknown),
                workout(.running, .confirmedIndoor),
                workout(.cycling, .confirmedIndoor),
                workout(.other("Rowing"), .confirmedIndoor),
            ]),
            now: now
        )
        #expect(future.sessions.map(\.title) == [
            "Elliptical", "Elliptical", "Elliptical", "Elliptical",
            "Indoor Run", "Indoor Cycle", "Indoor Rowing",
        ])
        #expect(future.sessions.prefix(4).allSatisfy { !$0.hasDistinctDisplayTitle && $0.activityTitle == "Elliptical" })
        #expect(future.notices.filter { $0.kind == .workoutAdded }.prefix(4).allSatisfy {
            $0.message == "Imported Elliptical from Apple Health."
        })
        #expect(future.ambiguousWorkoutIDs.isEmpty)

        let legacyIndoor = MatchedRunSession(
            title: "Indoor Elliptical",
            healthKitWorkout: workout(.other("Elliptical"), .confirmedIndoor)
        )
        let legacyOutdoor = MatchedRunSession(
            title: "Outdoor Elliptical",
            healthKitWorkout: workout(.other("Elliptical"), .confirmedOutdoor)
        )
        let legacyReview = MatchedRunSession(
            title: "  Elliptical (Needs Indoor Review)  ",
            healthKitWorkout: workout(.other("Elliptical"), .unknown)
        )
        let legacyBlank = MatchedRunSession(
            title: "   ",
            healthKitWorkout: workout(.other("Elliptical"), .unknown)
        )
        let customShort = MatchedRunSession(
            title: "Hotel Elliptical",
            healthKitWorkout: workout(.other("Elliptical"), .confirmedIndoor)
        )
        let customPrefixed = MatchedRunSession(
            title: "Indoor Elliptical Intervals",
            healthKitWorkout: workout(.other("Elliptical"), .confirmedIndoor)
        )
        let unrelatedRun = MatchedRunSession(
            title: "Indoor Run",
            healthKitWorkout: workout(.running, .confirmedIndoor)
        )
        let deletedLegacy = MatchedRunSession(
            title: "Indoor Elliptical",
            healthKitWorkout: workout(.other("Elliptical"), .confirmedIndoor)
        )

        #expect(legacyIndoor.displayTitle == "Elliptical")
        #expect(legacyOutdoor.displayTitle == "Elliptical")
        #expect(legacyReview.displayTitle == "Elliptical")
        #expect(legacyBlank.displayTitle == "Elliptical")
        #expect(!legacyIndoor.hasDistinctDisplayTitle)
        #expect(customShort.displayTitle == "Hotel Elliptical")
        #expect(customShort.hasDistinctDisplayTitle)
        #expect(customPrefixed.displayTitle == "Indoor Elliptical Intervals")
        #expect(customPrefixed.hasDistinctDisplayTitle)
        #expect(unrelatedRun.displayTitle == "Indoor Run")

        let migrated = HealthSyncCoordinator.reconcile(
            existingSessions: [legacyIndoor, legacyOutdoor, legacyReview, legacyBlank, customShort, customPrefixed, unrelatedRun, deletedLegacy],
            delta: HealthSyncDelta(deletedWorkoutIDs: [deletedLegacy.healthKitWorkout!.id]),
            now: now
        )
        #expect(migrated.sessions.map(\.title) == [
            "Elliptical", "Elliptical", "Elliptical", "Elliptical",
            "Hotel Elliptical", "Indoor Elliptical Intervals", "Indoor Run",
        ])
        #expect(Set(migrated.updatedSessionIDs) == Set([legacyIndoor.id, legacyOutdoor.id, legacyReview.id, legacyBlank.id]))
        #expect(migrated.notices.contains {
            $0.kind == .workoutDeletedSessionRemoved && $0.message.contains("\"Elliptical\"")
        })
    }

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
        #expect(preferences.healthHistoryBackfillVersion == 0)
    }

    @MainActor
    @Test func upgradeBackfillForcesFullRefreshOncePreservingHiddenAndDeletions() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let start = now.addingTimeInterval(-3600)
        let existingNoElevation = HealthKitWorkoutRecord(
            startDate: start,
            endDate: now.addingTimeInterval(-1800),
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: 5000,
            elevationAscendedMeters: nil
        )
        let deletedWorkout = HealthKitWorkoutRecord(
            startDate: start.addingTimeInterval(-7200),
            endDate: start.addingTimeInterval(-5400),
            indoorClassification: .confirmedIndoor
        )
        let hiddenWorkout = HealthKitWorkoutRecord(
            startDate: start.addingTimeInterval(-10_800),
            endDate: start.addingTimeInterval(-9000),
            indoorClassification: .confirmedOutdoor,
            elevationAscendedMeters: 210
        )
        let missedHistorical = HealthKitWorkoutRecord(
            startDate: start.addingTimeInterval(-365 * 86400),
            endDate: start.addingTimeInterval(-365 * 86400 + 1800),
            indoorClassification: .confirmedOutdoor,
            watchTotalDistanceMeters: 8000,
            elevationAscendedMeters: 345
        )
        var backfilledExisting = existingNoElevation
        backfilledExisting.elevationAscendedMeters = 128

        let initialAnchor = Data("RunLab.workouts.v4:initial".utf8)
        let nextAnchor = Data("RunLab.workouts.v4:next".utf8)
        let store = MockSessionStore(
            sessions: [.init(healthKitWorkout: existingNoElevation), .init(healthKitWorkout: deletedWorkout)],
            anchor: initialAnchor,
            hiddenHealthKitWorkoutIDs: [hiddenWorkout.id]
        )
        let health = BackfillRecordingHealthService()
        await health.setNextDelta(HealthSyncDelta(
            addedOrUpdatedWorkouts: [backfilledExisting, hiddenWorkout, missedHistorical],
            deletedWorkoutIDs: [deletedWorkout.id],
            newAnchorData: nextAnchor,
            syncedAt: now
        ))

        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        app.markHealthAuthorizationAlreadyRequested()
        #expect(app.preferences.healthHistoryBackfillVersion == 0)

        await health.setShouldFail(true)
        await app.syncHealthKit(forceFullRefresh: false)
        #expect(app.preferences.healthHistoryBackfillVersion == 0)
        #expect(try await store.loadPreferences().healthHistoryBackfillVersion == 0)
        #expect(try await store.loadHealthKitAnchor() == initialAnchor)
        #expect(await health.calls == [.init(anchor: initialAnchor, forceFullRefresh: true)])

        await health.setShouldFail(false)
        await app.syncIfStale(minimumInterval: 3600)
        #expect(app.preferences.healthHistoryBackfillVersion == RunLabAppStore.currentHealthHistoryBackfillVersion)
        #expect(try await store.loadPreferences().healthHistoryBackfillVersion == RunLabAppStore.currentHealthHistoryBackfillVersion)
        #expect(try await store.loadHealthKitAnchor() == nextAnchor)
        #expect(await health.calls == [
            .init(anchor: initialAnchor, forceFullRefresh: true),
            .init(anchor: initialAnchor, forceFullRefresh: true)
        ])

        let savedIDs = Set(app.realSessions.compactMap { $0.healthKitWorkout?.id })
        #expect(savedIDs == [existingNoElevation.id, missedHistorical.id])
        #expect(app.realSessions.first { $0.healthKitWorkout?.id == existingNoElevation.id }?.healthKitWorkout?.elevationAscendedMeters == 128)
        #expect(app.realSessions.first { $0.healthKitWorkout?.id == missedHistorical.id }?.healthKitWorkout?.elevationAscendedMeters == 345)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [hiddenWorkout.id])

        let incrementalAnchor = Data("RunLab.workouts.v4:incremental".utf8)
        await health.setNextDelta(HealthSyncDelta(newAnchorData: incrementalAnchor, syncedAt: now.addingTimeInterval(120)))
        await app.syncHealthKit(forceFullRefresh: false)
        #expect(await health.calls.last == .init(anchor: nextAnchor, forceFullRefresh: false))
        #expect(try await store.loadHealthKitAnchor() == incrementalAnchor)
    }

    @MainActor
    @Test func backfillRetriesWhenSavingPreferencesFails() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let store = PreferenceFailureStore()
        await store.setFailSaves(true)
        let health = BackfillRecordingHealthService()
        await health.setNextDelta(HealthSyncDelta(newAnchorData: Data([1]), syncedAt: now))

        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        await app.syncHealthKit(forceFullRefresh: false)
        #expect(app.preferences.healthHistoryBackfillVersion == 0)
        #expect(try await store.loadPreferences().healthHistoryBackfillVersion == 0)
        #expect(await health.calls == [.init(anchor: nil, forceFullRefresh: true)])

        await store.setFailSaves(false)
        await app.syncIfStale(minimumInterval: 3600)
        #expect(app.preferences.healthHistoryBackfillVersion == RunLabAppStore.currentHealthHistoryBackfillVersion)
        #expect(try await store.loadPreferences().healthHistoryBackfillVersion == RunLabAppStore.currentHealthHistoryBackfillVersion)
        #expect(await health.calls == [
            .init(anchor: nil, forceFullRefresh: true),
            .init(anchor: nil, forceFullRefresh: true)
        ])

        await app.syncIfStale(minimumInterval: 0)
        #expect(await health.calls.last == .init(anchor: nil, forceFullRefresh: false))
    }

    @MainActor
    @Test func v1BackfillPreferenceTriggersV2FullRefreshOnce() async throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let initialAnchor = Data("RunLab.workouts.v4:v1".utf8)
        let v2Anchor = Data("RunLab.workouts.v4:v2".utf8)
        let incrementalAnchor = Data("RunLab.workouts.v4:incremental".utf8)
        let store = MockSessionStore(anchor: initialAnchor)
        try await store.savePreferences(AppPreferences(healthHistoryBackfillVersion: 1))
        let health = BackfillRecordingHealthService()
        await health.setNextDelta(HealthSyncDelta(newAnchorData: v2Anchor, syncedAt: now))

        #expect(RunLabAppStore.currentHealthHistoryBackfillVersion == 2)
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        app.markHealthAuthorizationAlreadyRequested()
        #expect(app.preferences.healthHistoryBackfillVersion == 1)

        await app.syncIfStale(minimumInterval: 3600)
        #expect(app.preferences.healthHistoryBackfillVersion == 2)
        #expect(try await store.loadPreferences().healthHistoryBackfillVersion == 2)
        #expect(try await store.loadHealthKitAnchor() == v2Anchor)
        #expect(await health.calls == [.init(anchor: initialAnchor, forceFullRefresh: true)])

        await health.setNextDelta(HealthSyncDelta(newAnchorData: incrementalAnchor, syncedAt: now.addingTimeInterval(120)))
        await app.syncIfStale(minimumInterval: 0)
        #expect(await health.calls == [
            .init(anchor: initialAnchor, forceFullRefresh: true),
            .init(anchor: v2Anchor, forceFullRefresh: false)
        ])
        #expect(try await store.loadHealthKitAnchor() == incrementalAnchor)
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
        #expect(!app.effectiveVO2Max(for: pending.id).isAvailable)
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

    @MainActor
    @Test func indoorVO2ExportReportsStatusAndRetriesFailures() async throws {
        let now = Date()
        let start = now.addingTimeInterval(-1800)
        let workout = HealthKitWorkoutRecord(
            startDate: start, endDate: now, indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 4800,
            heartRateSamples: stride(from: 0.0, through: 1800, by: 5).map {
                HeartRateSample(timestamp: start.addingTimeInterval($0), bpm: 150)
            }
        )
        let belt = TreadmillSessionRecord(startDate: start.addingTimeInterval(-10), endDate: now.addingTimeInterval(10),
                                          captureMode: .ftmsLive, totalDistanceMeters: 4800)
        let session = SessionMatcher.confirmMatch(workout: workout, treadmill: belt)
        let store = MockSessionStore(sessions: [session])
        try await store.savePreferences(AppPreferences(syncIndoorVO2ToHealth: true,
                                                       profile: UserPhysiologyProfile(ageYears: 30)))
        let health = RecordingHealthService()
        await health.setNextSaveResult(.failed(message: "Apple Health is locked right now.", at: now))

        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        #expect(await health.writes.first?.first?.startDate == start)
        #expect(await health.writes.first?.first?.endDate == now)
        #expect(app.indoorVO2ExportStatus == .failed(message: "Apple Health is locked right now.", at: now))
        #expect(app.indoorVO2ExportStatus.isFailure)
        #expect(app.indoorVO2ExportStatus.canRetry)
        #expect(app.lastIndoorVO2ExportAt == nil)

        await health.setNextSaveResult(.saved(count: 1, skippedCount: 0, savedAt: now.addingTimeInterval(30)))
        await app.retryIndoorVO2Export()
        #expect(app.indoorVO2ExportStatus == .saved(count: 1, skippedCount: 0, at: now.addingTimeInterval(30)))
        #expect(!app.indoorVO2ExportStatus.isFailure)
        #expect(!app.indoorVO2ExportStatus.canRetry)
        #expect(app.lastIndoorVO2ExportAt == now.addingTimeInterval(30))

        await health.setNextSaveResult(.upToDate(skippedCount: 1, checkedAt: now.addingTimeInterval(60)))
        await app.syncIfStale()
        #expect(app.indoorVO2ExportStatus == .upToDate(skippedCount: 1, at: now.addingTimeInterval(60)))
        #expect(app.lastIndoorVO2ExportAt == now.addingTimeInterval(30))

        await health.setNextSaveResult(.writePermissionDenied)
        await app.syncIfStale()
        #expect(app.indoorVO2ExportStatus == .writePermissionDenied)
        #expect(app.indoorVO2ExportStatus.isFailure)
        #expect(app.indoorVO2ExportStatus.canRetry)
        let authCallsBeforeDeniedRetry = await health.authRequestCount
        await health.setNextSaveResult(.saved(count: 1, skippedCount: 0, savedAt: now.addingTimeInterval(90)))
        await app.retryIndoorVO2Export()
        #expect(await health.authRequestCount == authCallsBeforeDeniedRetry)
        #expect(app.indoorVO2ExportStatus == .saved(count: 1, skippedCount: 0, at: now.addingTimeInterval(90)))

        await health.setNextSaveResult(.writePermissionNotDetermined)
        await app.syncIfStale()
        #expect(app.indoorVO2ExportStatus == .writePermissionNotDetermined)
        #expect(app.indoorVO2ExportStatus.canRetry)
        await health.setAuthError(LocalStoreError.writeFailed("Denied"))
        await app.retryIndoorVO2Export()
        #expect(app.indoorVO2ExportStatus == .failed(message: "Apple Health authorization failed.", at: now))
        #expect(app.healthAuthState == .failed)

        await health.setAuthError(nil)
        await health.setAuthState(.requested)
        await health.setNextSaveResult(.versionLimitReached)
        await app.retryIndoorVO2Export()
        #expect(app.indoorVO2ExportStatus == .versionLimitReached)
        #expect(app.indoorVO2ExportStatus.isFailure)
        #expect(!app.indoorVO2ExportStatus.canRetry)

        await app.updateSyncIndoorVO2ToHealth(false)
        #expect(app.indoorVO2ExportStatus == .disabled)
        #expect(!app.indoorVO2ExportStatus.isFailure)
    }

    @MainActor
    @Test func indoorVO2PreferenceSaveFailureRevertsAndReportsError() async throws {
        let now = Date()
        let store = PreferenceFailureStore()
        await store.seed(AppPreferences(syncIndoorVO2ToHealth: false))
        let health = RecordingHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()

        await store.setFailSaves(true)
        let original = app.preferences
        await app.updateAppearance(original.appearance == .dark ? .light : .dark)
        await app.updateUnits(original.units == .metric ? .imperial : .metric)
        await app.toggleDemoMode(true)
        await app.updateProfile(.init(ageYears: 33))
        #expect(app.preferences == original)
        #expect(app.statusNotice?.tone == .error)
        await app.updateSyncIndoorVO2ToHealth(true)
        #expect(!app.preferences.syncIndoorVO2ToHealth)
        #expect(app.indoorVO2ExportStatus == .failed(message: "Could not save VO₂ sync preference.", at: now))
        #expect(await health.writes.isEmpty)
        #expect(await health.authRequestCount == 0)
    }

    @MainActor
    @Test func indoorVO2ExportReportsNoEligibleSamplesWhenEmpty() async throws {
        let now = Date()
        let store = MockSessionStore()
        try await store.savePreferences(AppPreferences(syncIndoorVO2ToHealth: true,
                                                       profile: UserPhysiologyProfile(ageYears: 30)))
        let health = RecordingHealthService()
        let app = RunLabAppStore(store: store, healthService: health, nowProvider: { now })
        await app.bootstrap()
        #expect(app.indoorVO2ExportStatus == .noEligibleSamples)
        #expect(!app.indoorVO2ExportStatus.isFailure)
        #expect(await health.writes.isEmpty)

        await app.toggleDemoMode(true)
        #expect(app.indoorVO2ExportStatus == .demoMode)
    }
}

private actor RecordingHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable = true
    private(set) var writes: [[IndoorVO2HealthSample]] = []
    private(set) var anchors: [Data?] = []
    private(set) var authRequestCount = 0
    private var authState: HealthAuthorizationState = .requested
    private var authError: (any Error)?
    private var nextSaveResult: IndoorVO2ExportResult?

    func setAuthState(_ state: HealthAuthorizationState) { authState = state }
    func setAuthError(_ error: (any Error)?) { authError = error }
    func setNextSaveResult(_ result: IndoorVO2ExportResult?) { nextSaveResult = result }

    func requestReadAuthorization() async throws -> HealthAuthorizationState {
        authRequestCount += 1
        if let authError { throw authError }
        return authState
    }
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        anchors.append(anchorData)
        return HealthSyncDelta(newAnchorData: Data([1]))
    }
    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async -> IndoorVO2ExportResult {
        writes.append(samples)
        return nextSaveResult ?? .saved(count: samples.count, skippedCount: 0, savedAt: Date())
    }
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] { [] }
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] { [] }
}

private actor BackfillRecordingHealthService: HealthKitServiceProtocol {
    struct FetchCall: Equatable {
        let anchor: Data?
        let forceFullRefresh: Bool
    }

    nonisolated let isHealthDataAvailable = true
    private(set) var calls: [FetchCall] = []
    private var nextDelta = HealthSyncDelta()
    private var shouldFail = false

    func setNextDelta(_ delta: HealthSyncDelta) { nextDelta = delta }
    func setShouldFail(_ fail: Bool) { shouldFail = fail }

    func requestReadAuthorization() async throws -> HealthAuthorizationState { .requested }

    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: anchorData, forceFullRefresh: false)
    }

    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        calls.append(FetchCall(anchor: anchorData, forceFullRefresh: forceFullRefresh))
        if shouldFail {
            throw LocalStoreError.writeFailed("Simulated HealthKit failure")
        }
        return nextDelta
    }

    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] { [] }
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] { [] }
}

private actor PreferenceFailureStore: SessionStoreProtocol {
    private var preferences = AppPreferences()
    private var failSaves = false

    func seed(_ preferences: AppPreferences) { self.preferences = preferences }
    func setFailSaves(_ fail: Bool) { failSaves = fail }

    func loadAllSessions() async throws -> [MatchedRunSession] { [] }
    func saveSession(_ session: MatchedRunSession) async throws {}
    func deleteSession(id: UUID) async throws {}
    func deleteAllRealSessions() async throws {}
    func loadPreferences() async throws -> AppPreferences { preferences }
    func savePreferences(_ preferences: AppPreferences) async throws {
        if failSaves { throw LocalStoreError.writeFailed("Disk full") }
        self.preferences = preferences
    }
    func loadHealthKitAnchor() async throws -> Data? { nil }
    func saveHealthKitAnchor(_ data: Data?) async throws {}
    func loadHiddenHealthKitWorkoutIDs() async throws -> Set<UUID> { [] }
    func saveHiddenHealthKitWorkoutIDs(_ ids: Set<UUID>) async throws {}
    func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample] { [] }
    func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws {}
}
