import Foundation
import Testing
@testable import RunLabCore

@Suite("Health Import, Deduplication, and Session Matching")
struct HealthAndMatchingTests {
    private static let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

    private static let watchSource = SampleSourceMetadata(
        sourceName: "Apple Watch SE",
        bundleIdentifier: "com.apple.health.watch.se",
        deviceModel: "Watch",
        isWatch: true
    )

    private static let backupWatchSource = SampleSourceMetadata(
        sourceName: "Apple Watch Ultra",
        bundleIdentifier: "com.apple.health.watch.ultra",
        deviceModel: "Watch",
        isWatch: true
    )

    private static let phoneSource = SampleSourceMetadata(
        sourceName: "iPhone",
        bundleIdentifier: "com.apple.health.iphone",
        deviceModel: "iPhone",
        isWatch: false
    )

    private static let thirdPartyPhoneSource = SampleSourceMetadata(
        sourceName: "Other Pedometer",
        bundleIdentifier: "com.example.pedometer",
        deviceModel: "iPhone",
        isWatch: false
    )

    // MARK: - SourceDeduplicator

    @Test("Watch + iPhone step samples never sum across devices and prefer exact Watch source")
    func deduplicateStepsWatchAndPhone() {
        let start = Self.baseDate
        let end = start.addingTimeInterval(1800)
        let window = TimeIntervalWindow(start: start, end: end)

        let samples = [
            QuantityIntervalSample(start: start, end: start.addingTimeInterval(900), value: 2400, source: Self.watchSource),
            QuantityIntervalSample(start: start.addingTimeInterval(900), end: end, value: 2450, source: Self.watchSource),
            QuantityIntervalSample(start: start, end: end, value: 4700, source: Self.phoneSource)
        ]

        let selection = SourceDeduplicator.selectSingleSourceSamples(
            samples,
            preferredSource: Self.watchSource,
            workoutWindow: window
        )

        #expect(selection.selectedSourceName == "Apple Watch SE")
        #expect(selection.selectedSamples.count == 2)
        #expect(selection.selectedSamples.reduce(0.0) { $0 + $1.value } == 4850)
        #expect(selection.droppedDuplicateSourceNames == ["iPhone"])
        #expect(selection.hasStraddlingCoalescedSamples == false)
    }

    @Test("Fallback priority selects Watch with highest coverage, then single non-Watch source")
    func deduplicateStepsFallbackPriority() {
        let start = Self.baseDate
        let end = start.addingTimeInterval(1200)
        let window = TimeIntervalWindow(start: start, end: end)

        let watchOnlyOther = [
            QuantityIntervalSample(start: start, end: start.addingTimeInterval(1000), value: 2600, source: Self.backupWatchSource),
            QuantityIntervalSample(start: start, end: end, value: 3000, source: Self.phoneSource)
        ]
        let watchResult = SourceDeduplicator.selectSingleSourceSamples(
            watchOnlyOther,
            preferredSource: Self.watchSource,
            workoutWindow: window
        )
        #expect(watchResult.selectedSourceName == "Apple Watch Ultra")
        #expect(watchResult.droppedDuplicateSourceNames == ["iPhone"])

        let nonWatchOnly = [
            QuantityIntervalSample(start: start, end: start.addingTimeInterval(400), value: 900, source: Self.thirdPartyPhoneSource),
            QuantityIntervalSample(start: start, end: start.addingTimeInterval(1100), value: 2800, source: Self.phoneSource)
        ]
        let phoneResult = SourceDeduplicator.selectSingleSourceSamples(
            nonWatchOnly,
            preferredSource: Self.watchSource,
            workoutWindow: window
        )
        #expect(phoneResult.selectedSourceName == "iPhone")
        #expect(phoneResult.droppedDuplicateSourceNames == ["Other Pedometer"])
    }

    @Test("Detects coalesced step samples straddling workout window by more than 15 seconds")
    func detectsStraddlingCoalescedSamples() {
        let start = Self.baseDate
        let end = start.addingTimeInterval(1800)
        let window = TimeIntervalWindow(start: start, end: end)

        let withinTolerance = [
            QuantityIntervalSample(
                start: start.addingTimeInterval(-15),
                end: end.addingTimeInterval(15),
                value: 4500,
                source: Self.watchSource
            )
        ]
        #expect(
            SourceDeduplicator.selectSingleSourceSamples(
                withinTolerance,
                preferredSource: Self.watchSource,
                workoutWindow: window
            ).hasStraddlingCoalescedSamples == false
        )

        let straddlingStart = [
            QuantityIntervalSample(
                start: start.addingTimeInterval(-16),
                end: end,
                value: 4600,
                source: Self.watchSource
            )
        ]
        #expect(
            SourceDeduplicator.selectSingleSourceSamples(
                straddlingStart,
                preferredSource: Self.watchSource,
                workoutWindow: window
            ).hasStraddlingCoalescedSamples == true
        )

        let straddlingEnd = [
            QuantityIntervalSample(
                start: start,
                end: end.addingTimeInterval(45),
                value: 4700,
                source: Self.watchSource
            )
        ]
        #expect(
            SourceDeduplicator.selectSingleSourceSamples(
                straddlingEnd,
                preferredSource: Self.watchSource,
                workoutWindow: window
            ).hasStraddlingCoalescedSamples == true
        )
    }

    @Test("Heart rate deduplication filters impossible values and prefers Watch on exact timestamp collision")
    func deduplicateHeartRate() {
        let t0 = Self.baseDate
        let t1 = t0.addingTimeInterval(5)
        let t2 = t0.addingTimeInterval(10)

        let input = [
            HeartRateSample(timestamp: t2, bpm: 155, source: Self.watchSource),
            HeartRateSample(timestamp: t0, bpm: 24, source: Self.watchSource),     // too low
            HeartRateSample(timestamp: t0, bpm: 241, source: Self.watchSource),    // too high
            HeartRateSample(timestamp: t1, bpm: 142, source: Self.phoneSource),
            HeartRateSample(timestamp: t1, bpm: 148, source: Self.watchSource),    // Watch wins collision
            HeartRateSample(timestamp: t0, bpm: 130, source: Self.phoneSource)
        ]

        let output = SourceDeduplicator.deduplicateHeartRateSamples(input)
        #expect(output.count == 3)
        #expect(output.map(\.timestamp) == [t0, t1, t2])
        #expect(output.map(\.bpm) == [130, 148, 155])
        #expect(output[1].source?.isWatch == true)
    }

    // MARK: - SessionMatcher

    @Test("Ranks overlapping treadmill candidates best-first and flags pause/gap warnings")
    func ranksMatchCandidates() {
        let start = Self.baseDate
        let workout = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            pauseIntervals: [TimeIntervalWindow(start: start.addingTimeInterval(600), end: start.addingTimeInterval(660))]
        )

        let best = TreadmillSessionRecord(
            startDate: start.addingTimeInterval(10),
            endDate: start.addingTimeInterval(1790),
            captureMode: .ftmsLive,
            machineLabel: "Best Overlap",
            interruptionIntervals: [TimeIntervalWindow(start: start.addingTimeInterval(605), end: start.addingTimeInterval(665))]
        )

        let partial = TreadmillSessionRecord(
            startDate: start.addingTimeInterval(900),
            endDate: start.addingTimeInterval(2100),
            captureMode: .ftmsLive,
            machineLabel: "Partial Overlap"
        )

        let nearMiss = TreadmillSessionRecord(
            startDate: start.addingTimeInterval(2000),
            endDate: start.addingTimeInterval(3200),
            captureMode: .manualConsole,
            machineLabel: "Near Miss"
        )

        let tooFar = TreadmillSessionRecord(
            startDate: start.addingTimeInterval(2500),
            endDate: start.addingTimeInterval(3500),
            captureMode: .ftmsLive,
            machineLabel: "Too Far"
        )

        let candidates = SessionMatcher.findMatchCandidates(
            workout: workout,
            treadmillSessions: [nearMiss, tooFar, partial, best],
            maxGapToleranceSeconds: 300
        )

        #expect(candidates.map { $0.treadmillSession.machineLabel } == [
            "Best Overlap",
            "Partial Overlap",
            "Near Miss"
        ])
        #expect(candidates[0].overlapSeconds == 1780)
        #expect(candidates[0].overlapRatio > 0.98)
        #expect(candidates[1].warnings.contains { $0.contains("Partial timestamp overlap") })
        #expect(candidates[2].warnings.contains { $0.contains("No direct timestamp overlap") })
        #expect(candidates[2].warnings.contains { $0.contains("Manual console") })
    }

    @Test("Subtracts multiple workout pauses and treadmill interruptions accurately")
    func multiPauseSubtraction() {
        let start = Self.baseDate
        let workoutWindow = TimeIntervalWindow(start: start, end: start.addingTimeInterval(1800))
        let treadmillWindow = TimeIntervalWindow(start: start.addingTimeInterval(100), end: start.addingTimeInterval(1700))

        let pauses = [
            TimeIntervalWindow(start: start.addingTimeInterval(300), end: start.addingTimeInterval(360)),
            TimeIntervalWindow(start: start.addingTimeInterval(900), end: start.addingTimeInterval(1020))
        ]
        let interruptions = [
            TimeIntervalWindow(start: start.addingTimeInterval(330), end: start.addingTimeInterval(400)), // overlaps pause 1
            TimeIntervalWindow(start: start.addingTimeInterval(1400), end: start.addingTimeInterval(1500))
        ]

        let moving = SessionMatcher.computeMatchedMovingIntervals(
            workoutWindow: workoutWindow,
            pauseIntervals: pauses,
            treadmillWindow: treadmillWindow,
            treadmillInterruptions: interruptions,
            clockOffsetSeconds: 0
        )

        let expected: [TimeIntervalWindow] = [
            TimeIntervalWindow(start: start.addingTimeInterval(100), end: start.addingTimeInterval(300)),
            TimeIntervalWindow(start: start.addingTimeInterval(400), end: start.addingTimeInterval(900)),
            TimeIntervalWindow(start: start.addingTimeInterval(1020), end: start.addingTimeInterval(1400)),
            TimeIntervalWindow(start: start.addingTimeInterval(1500), end: start.addingTimeInterval(1700))
        ]
        #expect(moving == expected)
        #expect(moving.reduce(0.0) { $0 + $1.duration } == 1280)
    }

    @Test("User clock offset adjusts moving intervals while retaining unmodified source timestamps")
    func userClockOffsetPreservesOriginals() {
        let start = Self.baseDate
        let workout = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1200)
        )
        // Treadmill clock is 120 seconds behind Watch clock.
        let treadmill = TreadmillSessionRecord(
            startDate: start.addingTimeInterval(-120),
            endDate: start.addingTimeInterval(1080),
            captureMode: .ftmsLive
        )

        let confirmedAt = start.addingTimeInterval(2000)
        let matched = SessionMatcher.confirmMatch(
            workout: workout,
            treadmill: treadmill,
            clockOffsetSeconds: 120,
            confirmedAt: confirmedAt
        )

        #expect(matched.matchMetadata?.userConfirmed == true)
        #expect(matched.matchMetadata?.clockOffsetSeconds == 120)
        #expect(matched.matchMetadata?.overlapSeconds == 1200)
        #expect(matched.matchMetadata?.overlapRatio == 1.0)
        #expect(matched.treadmillSession?.startDate == treadmill.startDate)
        #expect(matched.treadmillSession?.endDate == treadmill.endDate)
        #expect(matched.healthKitWorkout?.startDate == workout.startDate)
        #expect(matched.matchMetadata?.warnings.contains { $0.contains("explicit user clock offset") } == true)
    }

    @Test("SessionMatcher never auto-shifts timestamps to align HR peaks with speed peaks")
    func refusesToAutoShiftHRPeaks() {
        let start = Self.baseDate
        let hrSamples = (0..<120).map { idx in
            // HR peaks 40s after start (physiological lag).
            let bpm = (idx >= 8 && idx <= 12) ? 178.0 : 145.0
            return HeartRateSample(
                timestamp: start.addingTimeInterval(Double(idx * 5)),
                bpm: bpm,
                source: Self.watchSource
            )
        }
        let speedSamples = (0..<120).map { idx in
            // Speed peak happens right at t=0.
            let speed = idx <= 4 ? 4.8 : 3.0
            return TreadmillSample(
                timestamp: start.addingTimeInterval(Double(idx * 5)),
                elapsedMonotonicSeconds: Double(idx * 5),
                speedMetersPerSecond: speed
            )
        }

        let workout = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(600),
            heartRateSamples: hrSamples
        )
        let treadmill = TreadmillSessionRecord(
            startDate: start,
            endDate: start.addingTimeInterval(600),
            captureMode: .ftmsLive,
            samples: speedSamples
        )

        let matched = SessionMatcher.confirmMatch(workout: workout, treadmill: treadmill)
        #expect(matched.matchMetadata?.clockOffsetSeconds == 0)
        #expect(matched.healthKitWorkout?.startDate == start)
        #expect(matched.treadmillSession?.startDate == start)
        #expect(matched.matchMetadata?.matchedMovingIntervals == [TimeIntervalWindow(start: start, end: start.addingTimeInterval(600))])
    }

    // MARK: - HealthSyncCoordinator

    @Test("Duplicate UUID upsert updates workout in place while preserving treadmill data, match metadata, title, and notes")
    func duplicateUUIDUpsertPreservesMatch() {
        let workoutID = UUID()
        let start = Self.baseDate.addingTimeInterval(-10_000)
        let oldWorkout = HealthKitWorkoutRecord(
            id: workoutID,
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            watchTotalDistanceMeters: 4800,
            heartRateSamples: []
        )
        let treadmill = TreadmillSessionRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            captureMode: .ftmsLive,
            machineLabel: "T6",
            totalDistanceMeters: 5000
        )
        let metadata = SessionMatchMetadata(
            overlapSeconds: 1800,
            overlapRatio: 1.0,
            clockOffsetSeconds: 15,
            userConfirmed: true,
            confirmedAt: start.addingTimeInterval(2000),
            matchedMovingIntervals: [TimeIntervalWindow(start: start, end: start.addingTimeInterval(1800))]
        )
        let existing = MatchedRunSession(
            title: "Tempo Benchmark",
            notes: "Fan on high",
            healthKitWorkout: oldWorkout,
            treadmillSession: treadmill,
            matchMetadata: metadata
        )

        let updatedWorkout = HealthKitWorkoutRecord(
            id: workoutID,
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            watchTotalDistanceMeters: 4820,
            heartRateSamples: [HeartRateSample(timestamp: start.addingTimeInterval(10), bpm: 150, source: Self.watchSource)]
        )

        let result = HealthSyncCoordinator.reconcile(
            existingSessions: [existing],
            delta: HealthSyncDelta(addedOrUpdatedWorkouts: [updatedWorkout]),
            now: Self.baseDate
        )

        #expect(result.sessions.count == 1)
        #expect(result.addedSessionIDs.isEmpty)
        #expect(result.updatedSessionIDs == [existing.id])
        #expect(result.sessions[0].title == "Tempo Benchmark")
        #expect(result.sessions[0].notes == "Fan on high")
        #expect(result.sessions[0].treadmillSession == treadmill)
        #expect(result.sessions[0].matchMetadata == metadata)
        #expect(result.sessions[0].healthKitWorkout?.watchTotalDistanceMeters == 4820)
        #expect(result.sessions[0].healthKitWorkout?.heartRateSamples.count == 1)
    }

    @Test("Identifies recent (<72h), empty-HR, and low-HR-coverage workouts for delayed sample refresh")
    func identifiesDelayedSampleRefreshWorkouts() {
        let now = Self.baseDate

        let recentFullHR = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-1800),
            heartRateSamples: (0..<120).map {
                HeartRateSample(timestamp: now.addingTimeInterval(-3600 + Double($0 * 15)), bpm: 150, source: Self.watchSource)
            }
        )

        let oldEmptyHR = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-10 * 86_400),
            endDate: now.addingTimeInterval(-10 * 86_400 + 1800),
            heartRateSamples: []
        )

        let oldLowCoverageHR = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-10 * 86_400),
            endDate: now.addingTimeInterval(-10 * 86_400 + 1800),
            heartRateSamples: [
                HeartRateSample(timestamp: now.addingTimeInterval(-10 * 86_400 + 30), bpm: 140, source: Self.watchSource),
                HeartRateSample(timestamp: now.addingTimeInterval(-10 * 86_400 + 60), bpm: 145, source: Self.watchSource)
            ]
        )

        let oldHealthyHR = HealthKitWorkoutRecord(
            startDate: now.addingTimeInterval(-10 * 86_400),
            endDate: now.addingTimeInterval(-10 * 86_400 + 1800),
            heartRateSamples: (0..<90).map {
                HeartRateSample(timestamp: now.addingTimeInterval(-10 * 86_400 + Double($0 * 20)), bpm: 152, source: Self.watchSource)
            }
        )

        let existing = [
            MatchedRunSession(healthKitWorkout: recentFullHR),
            MatchedRunSession(healthKitWorkout: oldEmptyHR),
            MatchedRunSession(healthKitWorkout: oldLowCoverageHR),
            MatchedRunSession(healthKitWorkout: oldHealthyHR)
        ]

        let result = HealthSyncCoordinator.reconcile(existingSessions: existing, delta: HealthSyncDelta(), now: now)
        #expect(Set(result.workoutIDsNeedingSampleRefresh) == Set([recentFullHR.id, oldEmptyHR.id, oldLowCoverageHR.id]))
        #expect(!result.workoutIDsNeedingSampleRefresh.contains(oldHealthyHR.id))
    }

    @Test("Deletion reconciliation removes Watch-only sessions and preserves matched treadmill sessions")
    func deletionReconciliation() {
        let watchOnlyID = UUID()
        let matchedID = UUID()
        let start = Self.baseDate

        let watchOnlySession = MatchedRunSession(
            title: "Watch Only",
            healthKitWorkout: HealthKitWorkoutRecord(id: watchOnlyID, startDate: start, endDate: start.addingTimeInterval(1200))
        )
        let treadmill = TreadmillSessionRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1200),
            captureMode: .ftmsLive,
            totalDistanceMeters: 3200
        )
        let matchedSession = MatchedRunSession(
            title: "Matched Run",
            healthKitWorkout: HealthKitWorkoutRecord(id: matchedID, startDate: start, endDate: start.addingTimeInterval(1200)),
            treadmillSession: treadmill,
            matchMetadata: SessionMatchMetadata(overlapSeconds: 1200, overlapRatio: 1.0, userConfirmed: true)
        )
        let demoSession = MatchedRunSession(
            title: "Demo Run",
            healthKitWorkout: HealthKitWorkoutRecord(id: matchedID, startDate: start, endDate: start.addingTimeInterval(1200)),
            treadmillSession: TreadmillSessionRecord(startDate: start, endDate: start.addingTimeInterval(1200), captureMode: .syntheticDemo),
            isDemo: true
        )

        let result = HealthSyncCoordinator.reconcile(
            existingSessions: [watchOnlySession, matchedSession, demoSession],
            delta: HealthSyncDelta(deletedWorkoutIDs: [watchOnlyID, matchedID]),
            now: start.addingTimeInterval(3600)
        )

        #expect(result.deletedSessionIDs == [watchOnlySession.id])
        #expect(result.unlinkedSessionIDs == [matchedSession.id])
        #expect(result.sessions.count == 2)

        let preserved = result.sessions.first { $0.id == matchedSession.id }
        #expect(preserved?.treadmillSession == treadmill)
        #expect(preserved?.healthKitWorkout == nil)
        #expect(preserved?.matchMetadata == nil)
        #expect(result.notices.contains { $0.kind == .workoutDeletedTreadmillPreserved })
        #expect(result.notices.contains { $0.kind == .workoutDeletedSessionRemoved })

        // Demo session must remain completely untouched even on UUID collision.
        let preservedDemo = result.sessions.first { $0.id == demoSession.id }
        #expect(preservedDemo?.healthKitWorkout?.id == matchedID)
    }

    @Test("Keeps ambiguous indoor workouts visible and flagged, and imports confirmed outdoor runs")
    func ambiguousIndoorClassification() {
        let ambiguousWorkout = HealthKitWorkoutRecord(
            startDate: Self.baseDate,
            endDate: Self.baseDate.addingTimeInterval(1500),
            indoorClassification: .ambiguousNeedsReview
        )
        let outdoorWorkout = HealthKitWorkoutRecord(
            startDate: Self.baseDate,
            endDate: Self.baseDate.addingTimeInterval(1500),
            indoorClassification: .confirmedOutdoor
        )

        let result = HealthSyncCoordinator.reconcile(
            existingSessions: [],
            delta: HealthSyncDelta(addedOrUpdatedWorkouts: [ambiguousWorkout, outdoorWorkout]),
            now: Self.baseDate
        )

        #expect(result.sessions.map(\.healthKitWorkout) == [ambiguousWorkout, outdoorWorkout])
        #expect(result.ambiguousWorkoutIDs == [ambiguousWorkout.id])
        #expect(result.notices.contains { $0.kind == .ambiguousIndoorNeedsReview })
        #expect(result.sessions.last?.title == "Outdoor Run")
    }

    @Test("performSync refreshes delayed samples, preserves demo isolation, and persists anchor after local writes")
    func performSyncEndToEndAndAnchorPersistence() async throws {
        let now = Self.baseDate
        let workoutID = UUID()
        let initialAnchor = Data("anchor-v1".utf8)
        let nextAnchor = Data("anchor-v2".utf8)

        let initialWorkout = HealthKitWorkoutRecord(
            id: workoutID,
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-1800),
            heartRateSamples: []
        )
        let refreshedWorkout = HealthKitWorkoutRecord(
            id: workoutID,
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-1800),
            heartRateSamples: [
                HeartRateSample(timestamp: now.addingTimeInterval(-3500), bpm: 151, source: Self.watchSource)
            ]
        )
        let vo2 = OutdoorVO2MaxSample(date: now.addingTimeInterval(-86_400), vo2MaxMLKgMin: 48.5)

        let mockHealth = MockHealthKitService(
            delta: HealthSyncDelta(
                outdoorVO2MaxSamples: [vo2],
                detectedAgeYears: 17,
                newAnchorData: nextAnchor,
                syncedAt: now
            ),
            refreshedWorkouts: [refreshedWorkout]
        )
        let mockStore = MockSessionStore(sessions: [.init(healthKitWorkout: initialWorkout)], anchor: initialAnchor)

        let summary = try await HealthSyncCoordinator.performSync(
            healthService: mockHealth,
            store: mockStore,
            now: now
        )

        #expect(summary.refreshedWorkoutCount == 1)
        #expect(summary.mergedVO2MaxCount == 1)
        #expect(await mockHealth.lastReceivedAnchor == initialAnchor)
        #expect(await mockHealth.refreshedWorkoutIDs == [workoutID])
        #expect(try await mockStore.loadHealthKitAnchor() == nextAnchor)

        let savedSessions = try await mockStore.loadAllSessions()
        #expect(savedSessions.count == 1)
        #expect(savedSessions[0].healthKitWorkout?.heartRateSamples.count == 1)
        #expect(try await mockStore.loadOutdoorVO2Samples().count == 1)
        #expect(try await mockStore.loadPreferences().profile.ageYears == 17)

        _ = try await HealthSyncCoordinator.performSync(
            healthService: mockHealth,
            store: mockStore,
            forceFullRefresh: true,
            now: now
        )
        #expect(await mockHealth.lastReceivedAnchor == nextAnchor)
        #expect(await mockHealth.forcedRefresh)
    }
}

// MARK: - Mocks

actor MockHealthKitService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable: Bool = true
    private let delta: HealthSyncDelta
    private let refreshedWorkouts: [HealthKitWorkoutRecord]
    private(set) var fetchCount = 0
    private(set) var lastReceivedAnchor: Data?
    private(set) var forcedRefresh = false
    private(set) var refreshedWorkoutIDs: [UUID] = []

    init(delta: HealthSyncDelta, refreshedWorkouts: [HealthKitWorkoutRecord] = []) {
        self.delta = delta
        self.refreshedWorkouts = refreshedWorkouts
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState {
        .requested
    }

    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        forcedRefresh = forceFullRefresh
        return try await fetchWorkoutDelta(anchorData: anchorData)
    }

    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        fetchCount += 1
        lastReceivedAnchor = anchorData
        return delta
    }

    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] {
        refreshedWorkoutIDs = workoutIDs
        let idSet = Set(workoutIDs)
        return refreshedWorkouts.filter { idSet.contains($0.id) }
    }

    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] {
        Array(delta.outdoorVO2MaxSamples.prefix(limit))
    }

}

actor MockSessionStore: SessionStoreProtocol {
    private var beforeSave: (@Sendable () async -> Void)?

    func onSave(_ action: @escaping @Sendable () async -> Void) {
        beforeSave = action
    }

    private var sessions: [UUID: MatchedRunSession] = [:]
    private var preferences: AppPreferences = AppPreferences()
    private var anchor: Data?
    private var hiddenHealthKitWorkoutIDs: Set<UUID> = []
    private var vo2Samples: [OutdoorVO2MaxSample] = []

    init(
        sessions: [MatchedRunSession] = [],
        anchor: Data? = nil,
        hiddenHealthKitWorkoutIDs: Set<UUID> = []
    ) {
        for session in sessions {
            self.sessions[session.id] = session
        }
        self.anchor = anchor
        self.hiddenHealthKitWorkoutIDs = hiddenHealthKitWorkoutIDs
    }

    func loadAllSessions() async throws -> [MatchedRunSession] {
        Array(sessions.values)
    }

    private var rejectLinkedWrites = false

    func rejectHealthLinks() { rejectLinkedWrites = true }

    func saveSession(_ session: MatchedRunSession) async throws {
        if rejectLinkedWrites, session.exportedWorkoutID != nil { throw LocalStoreError.writeFailed("Link failed") }
        await beforeSave?()
        sessions[session.id] = session
    }

    func deleteSession(id: UUID) async throws {
        sessions.removeValue(forKey: id)
    }

    func deleteAllRealSessions() async throws {
        sessions = sessions.filter { $0.value.isDemo }
    }

    private var failPreferenceRead = false

    func failNextPreferenceRead() { failPreferenceRead = true }

    func loadPreferences() async throws -> AppPreferences {
        if failPreferenceRead {
            failPreferenceRead = false
            throw CocoaError(.fileReadNoPermission)
        }
        return preferences
    }

    func savePreferences(_ preferences: AppPreferences) async throws {
        self.preferences = preferences
    }

    func loadHealthKitAnchor() async throws -> Data? {
        anchor
    }

    func saveHealthKitAnchor(_ data: Data?) async throws {
        anchor = data
    }

    func loadHiddenHealthKitWorkoutIDs() async throws -> Set<UUID> {
        hiddenHealthKitWorkoutIDs
    }

    func saveHiddenHealthKitWorkoutIDs(_ ids: Set<UUID>) async throws {
        hiddenHealthKitWorkoutIDs = ids
    }

    func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample] {
        vo2Samples
    }

    func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws {
        vo2Samples = samples
    }
}
