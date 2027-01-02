import Foundation

public struct TemporaryHealthReadError: Error {
    public let underlying: any Error

    public init(_ underlying: any Error) {
        self.underlying = underlying
    }
}

public struct HealthReconciliationNotice: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case workoutAdded
        case workoutUpdated
        case workoutDeletedSessionRemoved
        case workoutDeletedTreadmillPreserved
        case ambiguousIndoorNeedsReview
    }

    public let id: UUID
    public let kind: Kind
    public let sessionID: UUID?
    public let workoutID: UUID?
    public let message: String

    public init(
        id: UUID = UUID(),
        kind: Kind,
        sessionID: UUID? = nil,
        workoutID: UUID? = nil,
        message: String
    ) {
        self.id = id
        self.kind = kind
        self.sessionID = sessionID
        self.workoutID = workoutID
        self.message = message
    }
}

public struct HealthReconciliationResult: Sendable, Equatable {
    public let sessions: [MatchedRunSession]
    public let addedSessionIDs: [UUID]
    public let updatedSessionIDs: [UUID]
    public let deletedSessionIDs: [UUID]
    public let unlinkedSessionIDs: [UUID]
    public let ambiguousWorkoutIDs: [UUID]
    public let workoutIDsNeedingSampleRefresh: [UUID]
    public let notices: [HealthReconciliationNotice]
    public let newAnchorData: Data?

    public init(
        sessions: [MatchedRunSession],
        addedSessionIDs: [UUID] = [],
        updatedSessionIDs: [UUID] = [],
        deletedSessionIDs: [UUID] = [],
        unlinkedSessionIDs: [UUID] = [],
        ambiguousWorkoutIDs: [UUID] = [],
        workoutIDsNeedingSampleRefresh: [UUID] = [],
        notices: [HealthReconciliationNotice] = [],
        newAnchorData: Data? = nil
    ) {
        self.sessions = sessions
        self.addedSessionIDs = addedSessionIDs
        self.updatedSessionIDs = updatedSessionIDs
        self.deletedSessionIDs = deletedSessionIDs
        self.unlinkedSessionIDs = unlinkedSessionIDs
        self.ambiguousWorkoutIDs = ambiguousWorkoutIDs
        self.workoutIDsNeedingSampleRefresh = workoutIDsNeedingSampleRefresh
        self.notices = notices
        self.newAnchorData = newAnchorData
    }
}

public struct HealthSyncExecutionSummary: Sendable, Equatable {
    public let reconciliation: HealthReconciliationResult
    public let refreshedWorkoutCount: Int
    public var sampleRefreshFailed = false
    public let mergedVO2MaxCount: Int
    public let detectedAgeYears: Int?
    public let detectedRestingHeartRateBPM: Double?
    public let syncedAt: Date

    public init(
        reconciliation: HealthReconciliationResult,
        refreshedWorkoutCount: Int,
        mergedVO2MaxCount: Int,
        detectedAgeYears: Int?,
        detectedRestingHeartRateBPM: Double? = nil,
        syncedAt: Date
    ) {
        self.reconciliation = reconciliation
        self.refreshedWorkoutCount = refreshedWorkoutCount
        self.mergedVO2MaxCount = mergedVO2MaxCount
        self.detectedAgeYears = detectedAgeYears
        self.detectedRestingHeartRateBPM = detectedRestingHeartRateBPM
        self.syncedAt = syncedAt
    }
}

extension UserPhysiologyProfile {
    mutating func fillMissingMeasurements(age: Int?, restingHR: Double?) {
        if let age, (10...95).contains(age), !isAgeManuallySet { ageYears = age }
        if let restingHR, (30...110).contains(restingHR) { restingHeartRateBPM = restingHR }
    }
}

public enum HealthSyncCoordinator: Sendable {
    public static let delayedSampleLookbackSeconds: TimeInterval = 72 * 3600
    public static let minimumHeartRateCoverageRatio: Double = 0.50
    public static let heartRateCoverageHalfWindowSeconds: TimeInterval = 15

    /// Computes the fraction of active workout duration covered by at least one valid HR sample
    /// within ±`heartRateCoverageHalfWindowSeconds`.
    public static func heartRateCoverageRatio(for workout: HealthKitWorkoutRecord) -> Double {
        let dedupedHR = SourceDeduplicator.deduplicateHeartRateSamples(workout.heartRateSamples)
        guard !dedupedHR.isEmpty else { return 0 }

        let activeWindows = SourceDeduplicator.subtractWindows(
            from: [workout.window],
            removing: workout.pauseIntervals
        )
        let denominator = activeWindows.isEmpty
            ? max(workout.activeDurationSeconds, workout.window.duration)
            : activeWindows.reduce(0.0) { $0 + $1.duration }

        guard denominator > 0 else { return 1 }

        let targetWindows = activeWindows.isEmpty ? [workout.window] : activeWindows
        let rawCoverage = dedupedHR.map { sample in
            TimeIntervalWindow(
                start: sample.timestamp.addingTimeInterval(-heartRateCoverageHalfWindowSeconds),
                end: sample.timestamp.addingTimeInterval(heartRateCoverageHalfWindowSeconds)
            )
        }
        let mergedCoverage = SourceDeduplicator.mergedWindows(rawCoverage)

        var coveredSeconds: TimeInterval = 0
        for target in targetWindows {
            for span in mergedCoverage {
                coveredSeconds += target.overlapDuration(with: span)
            }
        }

        return min(1.0, max(0.0, coveredSeconds / denominator))
    }

    /// Returns true if a workout finished within the last 72h, has no HR samples, or has low HR coverage.
    public static func needsSampleRefresh(
        _ workout: HealthKitWorkoutRecord,
        now: Date = Date()
    ) -> Bool {
        if now.timeIntervalSince(workout.endDate) <= delayedSampleLookbackSeconds {
            return true
        }
        if workout.didReadHeartRateSeries == true, let activity = workout.activity, activity != .running,
           (0..<86400).contains(now.timeIntervalSince(workout.lastSyncedAt)) {
            return false
        }
        if workout.heartRateSamples.isEmpty {
            return true
        }
        if heartRateCoverageRatio(for: workout) < minimumHeartRateCoverageRatio {
            return true
        }
        return false
    }

    /// Pure reconciliation of an incoming `HealthSyncDelta` against existing local sessions.
    ///
    /// Guarantees:
    /// - Demo sessions (`isDemo == true`) are never merged with, updated by, or deleted by real HealthKit deltas.
    /// - Duplicate HealthKit UUIDs update the workout in place while preserving linked treadmill data, match metadata, title, and notes.
    /// - Deleting a Watch-only session removes it; deleting a matched workout preserves the treadmill session and clears match metadata.
    /// - Ambiguous indoor workouts remain visible and flagged for user review.
    public static func reconcile(
        existingSessions: [MatchedRunSession],
        delta: HealthSyncDelta,
        hiddenWorkoutIDs: Set<UUID> = [],
        now: Date = Date()
    ) -> HealthReconciliationResult {
        var sessions = existingSessions
        var addedSessionIDs: [UUID] = []
        var updatedSessionIDs: [UUID] = []
        var deletedSessionIDs: [UUID] = []
        var unlinkedSessionIDs: [UUID] = []
        var notices: [HealthReconciliationNotice] = []

        var realSessionIndexByWorkoutID: [UUID: Int] = [:]
        for (index, session) in sessions.enumerated() where !session.isDemo {
            if let workoutID = session.healthKitWorkout?.id {
                realSessionIndexByWorkoutID[workoutID] = index
            }
        }

        // 1. Upsert incoming workouts (never touching demo sessions or locally hidden workouts).
        for var incomingWorkout in delta.addedOrUpdatedWorkouts {
            if hiddenWorkoutIDs.contains(incomingWorkout.id) {
                continue
            }
            let activity = incomingWorkout.activity ?? .running
            if !activity.supportsTreadmill && incomingWorkout.indoorClassification == .ambiguousNeedsReview {
                incomingWorkout.indoorClassification = .unknown
            }

            if let existingIndex = realSessionIndexByWorkoutID[incomingWorkout.id],
               let cached = sessions[existingIndex].healthKitWorkout {
                var updated = sessions[existingIndex]
                if cached.indoorClassification == .confirmedIndoor || cached.indoorClassification == .confirmedOutdoor,
                   incomingWorkout.indoorClassification == .ambiguousNeedsReview {
                    incomingWorkout.indoorClassification = cached.indoorClassification
                }
                incomingWorkout.didReadHeartRateSeries = incomingWorkout.didReadHeartRateSeries ?? cached.didReadHeartRateSeries
                incomingWorkout.workoutAverageHeartRateBPM = incomingWorkout.workoutAverageHeartRateBPM ?? cached.workoutAverageHeartRateBPM
                incomingWorkout.workoutPeakHeartRateBPM = incomingWorkout.workoutPeakHeartRateBPM ?? cached.workoutPeakHeartRateBPM
                if incomingWorkout.heartRateSamples.isEmpty {
                    incomingWorkout.heartRateSamples = cached.heartRateSamples
                }
                if incomingWorkout.watchDistanceSamples.isEmpty {
                    incomingWorkout.watchDistanceSamples = cached.watchDistanceSamples
                }
                if incomingWorkout.stepCountSamples.isEmpty {
                    incomingWorkout.stepCountSamples = cached.stepCountSamples
                }
                if incomingWorkout.watchStrideLengthSamples.isEmpty {
                    incomingWorkout.watchStrideLengthSamples = cached.watchStrideLengthSamples
                }
                if incomingWorkout.watchRunningSpeedSamples.isEmpty {
                    incomingWorkout.watchRunningSpeedSamples = cached.watchRunningSpeedSamples
                }
                if incomingWorkout.watchGroundContactTimeSamples.isEmpty {
                    incomingWorkout.watchGroundContactTimeSamples = cached.watchGroundContactTimeSamples
                }
                incomingWorkout.watchTotalDistanceMeters = incomingWorkout.watchTotalDistanceMeters ?? cached.watchTotalDistanceMeters
                incomingWorkout.fitnessMachineDurationSeconds = incomingWorkout.fitnessMachineDurationSeconds ?? cached.fitnessMachineDurationSeconds
                incomingWorkout.elevationAscendedMeters = incomingWorkout.elevationAscendedMeters ?? cached.elevationAscendedMeters
                incomingWorkout.cardioRecoveryBPM = incomingWorkout.cardioRecoveryBPM ?? cached.cardioRecoveryBPM
                if incomingWorkout.activeKilocalories == nil {
                    incomingWorkout.activeKilocalories = cached.activeKilocalories
                }
                if incomingWorkout.activeKilocalories == cached.activeKilocalories {
                    incomingWorkout.totalKilocalories = incomingWorkout.totalKilocalories ?? cached.totalKilocalories
                }
                updated.healthKitWorkout = incomingWorkout
                updated.title = updated.displayTitle
                updated.updatedAt = now
                sessions[existingIndex] = updated

                if !updatedSessionIDs.contains(updated.id) {
                    updatedSessionIDs.append(updated.id)
                }
                notices.append(
                    HealthReconciliationNotice(
                        kind: .workoutUpdated,
                        sessionID: updated.id,
                        workoutID: incomingWorkout.id,
                        message: "Updated Apple Health workout data while preserving session details."
                    )
                )
                if incomingWorkout.indoorClassification == .ambiguousNeedsReview {
                    notices.append(
                        HealthReconciliationNotice(
                            kind: .ambiguousIndoorNeedsReview,
                            sessionID: updated.id,
                            workoutID: incomingWorkout.id,
                            message: "Workout is missing indoor/outdoor metadata in HealthKit. Review and classify."
                        )
                    )
                }
            } else {
                let defaultTitle: String = if activity == .other("Elliptical") {
                    activity.name
                } else {
                    switch incomingWorkout.indoorClassification {
                    case .confirmedIndoor: "Indoor \(activity.name)"
                    case .confirmedOutdoor: "Outdoor \(activity.name)"
                    case .ambiguousNeedsReview: "\(activity.name) (Needs Indoor Review)"
                    case .unknown: activity.name
                    }
                }
                let newSession = MatchedRunSession(
                    title: defaultTitle,
                    healthKitWorkout: incomingWorkout,
                    treadmillSession: nil,
                    matchMetadata: nil,
                    isDemo: false,
                    createdAt: now,
                    updatedAt: now
                )
                let newIndex = sessions.count
                sessions.append(newSession)
                realSessionIndexByWorkoutID[incomingWorkout.id] = newIndex
                addedSessionIDs.append(newSession.id)

                notices.append(
                    HealthReconciliationNotice(
                        kind: .workoutAdded,
                        sessionID: newSession.id,
                        workoutID: incomingWorkout.id,
                        message: "Imported \(defaultTitle) from Apple Health."
                    )
                )
                if incomingWorkout.indoorClassification == .ambiguousNeedsReview {
                    notices.append(
                        HealthReconciliationNotice(
                            kind: .ambiguousIndoorNeedsReview,
                            sessionID: newSession.id,
                            workoutID: incomingWorkout.id,
                            message: "Workout is missing indoor/outdoor metadata in HealthKit. Review and classify."
                        )
                    )
                }
            }
        }

        // 2. Reconcile deletions (preserve treadmill/manual sessions; remove Watch-only sessions; never touch demo).
        let deletedIDSet = Set(delta.deletedWorkoutIDs)
        if !deletedIDSet.isEmpty {
            var retainedSessions: [MatchedRunSession] = []
            retainedSessions.reserveCapacity(sessions.count)

            for var session in sessions {
                guard !session.isDemo,
                      let workoutID = session.healthKitWorkout?.id,
                      deletedIDSet.contains(workoutID) else {
                    retainedSessions.append(session)
                    continue
                }

                if session.treadmillSession != nil {
                    session.healthKitWorkout = nil
                    session.matchMetadata = nil
                    session.updatedAt = now
                    retainedSessions.append(session)

                    if !unlinkedSessionIDs.contains(session.id) {
                        unlinkedSessionIDs.append(session.id)
                    }
                    if !updatedSessionIDs.contains(session.id) {
                        updatedSessionIDs.append(session.id)
                    }
                    notices.append(
                        HealthReconciliationNotice(
                            kind: .workoutDeletedTreadmillPreserved,
                            sessionID: session.id,
                            workoutID: workoutID,
                            message: "Apple Health workout was deleted; preserved treadmill session \"\(session.displayTitle)\" and cleared the match link."
                        )
                    )
                } else {
                    deletedSessionIDs.append(session.id)
                    notices.append(
                        HealthReconciliationNotice(
                            kind: .workoutDeletedSessionRemoved,
                            sessionID: session.id,
                            workoutID: workoutID,
                            message: "Removed Watch-only session \"\(session.displayTitle)\" because its Apple Health workout was deleted."
                        )
                    )
                }
            }

            sessions = retainedSessions
        }

        var ambiguousWorkoutIDs: [UUID] = []
        var workoutIDsNeedingSampleRefresh: [UUID] = []
        var seenRefreshIDs: Set<UUID> = []

        for index in sessions.indices where !sessions[index].isDemo {
            let normalizedTitle = sessions[index].displayTitle
            if sessions[index].title != normalizedTitle {
                sessions[index].title = normalizedTitle
                sessions[index].updatedAt = now
                if !updatedSessionIDs.contains(sessions[index].id) {
                    updatedSessionIDs.append(sessions[index].id)
                }
            }
            guard let workout = sessions[index].healthKitWorkout,
                  !hiddenWorkoutIDs.contains(workout.id) else { continue }
            if sessions[index].activity.supportsTreadmill && workout.indoorClassification == .ambiguousNeedsReview {
                ambiguousWorkoutIDs.append(workout.id)
            }
            if needsSampleRefresh(workout, now: now), seenRefreshIDs.insert(workout.id).inserted {
                workoutIDsNeedingSampleRefresh.append(workout.id)
            }
        }

        return HealthReconciliationResult(
            sessions: sessions,
            addedSessionIDs: addedSessionIDs,
            updatedSessionIDs: updatedSessionIDs,
            deletedSessionIDs: deletedSessionIDs,
            unlinkedSessionIDs: unlinkedSessionIDs,
            ambiguousWorkoutIDs: ambiguousWorkoutIDs,
            workoutIDsNeedingSampleRefresh: workoutIDsNeedingSampleRefresh,
            notices: notices,
            newAnchorData: delta.newAnchorData
        )
    }

    /// Executes an anchored HealthKit sync, optionally refreshes delayed samples for known/recent
    /// workouts, persists all local session updates, and commits the new anchor only after local writes succeed.
    public static func performSync(
        healthService: any HealthKitServiceProtocol,
        store: any SessionStoreProtocol,
        forceFullRefresh: Bool = false,
        persistDetectedProfile: Bool = true,
        now: Date = Date()
    ) async throws -> HealthSyncExecutionSummary {
        let anchor = try await store.loadHealthKitAnchor()
        let delta = try await readWithTemporaryRetry(delays: deltaRetryDelays) {
            try await healthService.fetchWorkoutDelta(anchorData: anchor, forceFullRefresh: forceFullRefresh)
        }
        var existingSessions = try await store.loadAllSessions()
        let hiddenWorkoutIDs = try await store.loadHiddenHealthKitWorkoutIDs()

        var reconciliation = reconcile(
            existingSessions: existingSessions,
            delta: delta,
            hiddenWorkoutIDs: hiddenWorkoutIDs,
            now: now
        )

        var sampleRefreshFailed = false
        var refreshedWorkoutCount = 0
        let fetched = Set(delta.addedOrUpdatedWorkouts.map(\.id))
        let refreshTargetIDs = reconciliation.workoutIDsNeedingSampleRefresh.filter {
            !fetched.contains($0) && !hiddenWorkoutIDs.contains($0)
        }
        if !refreshTargetIDs.isEmpty {
            let refreshedWorkouts: [HealthKitWorkoutRecord]
            do {
                refreshedWorkouts = try await readWithTemporaryRetry(delays: sampleRefreshRetryDelays) {
                    try await healthService.refreshSamples(forWorkoutIDs: refreshTargetIDs)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                sampleRefreshFailed = true
                refreshedWorkouts = []
            }

            existingSessions = try await store.loadAllSessions()
            let latestHiddenIDs = try await store.loadHiddenHealthKitWorkoutIDs()
            let existingIDs = Set(existingSessions.filter { !$0.isDemo }.compactMap { $0.healthKitWorkout?.id })
            let eligibleIDs = Set(refreshTargetIDs).intersection(existingIDs).subtracting(latestHiddenIDs)
            let refreshed = refreshedWorkouts.filter { eligibleIDs.contains($0.id) }
            refreshedWorkoutCount = refreshed.count
            var mergedDelta = delta
            mergedDelta.addedOrUpdatedWorkouts.append(contentsOf: refreshed)
            reconciliation = reconcile(
                existingSessions: existingSessions,
                delta: mergedDelta,
                hiddenWorkoutIDs: latestHiddenIDs,
                now: now
            )
        }

        // Persist session deletions and updates BEFORE committing the new anchor.
        let originals = Dictionary(existingSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for deletedID in reconciliation.deletedSessionIDs {
            try await store.applyHealthChange(id: deletedID, expected: originals[deletedID], replacement: nil)
        }

        let unlinkedWorkoutIDBySessionID: [UUID: UUID] = Dictionary(
            reconciliation.notices.compactMap { notice in
                guard notice.kind == .workoutDeletedTreadmillPreserved,
                      let sessionID = notice.sessionID,
                      let workoutID = notice.workoutID else { return nil }
                return (sessionID, workoutID)
            },
            uniquingKeysWith: { first, _ in first }
        )

        let dirtySessionIDs = Set(reconciliation.addedSessionIDs)
            .union(reconciliation.updatedSessionIDs)
            .union(reconciliation.unlinkedSessionIDs)
        for session in reconciliation.sessions where dirtySessionIDs.contains(session.id) {
            if !session.isDemo,
               let workoutID = session.healthKitWorkout?.id ?? unlinkedWorkoutIDBySessionID[session.id] {
                let currentHiddenIDs = try await store.loadHiddenHealthKitWorkoutIDs()
                if currentHiddenIDs.contains(workoutID) {
                    continue
                }
            }
            try await store.applyHealthChange(id: session.id, expected: originals[session.id], replacement: session)
        }

        var mergedVO2Count = 0
        if delta.didFetchOutdoorVO2Max || !delta.outdoorVO2MaxSamples.isEmpty {
            let existingVO2 = delta.didFetchOutdoorVO2Max ? [] : try await store.loadOutdoorVO2Samples()
            var byID: [UUID: OutdoorVO2MaxSample] = [:]
            for sample in existingVO2 {
                byID[sample.id] = sample
            }
            for sample in delta.outdoorVO2MaxSamples {
                byID[sample.id] = sample
            }
            let merged = byID.values.sorted(by: OutdoorVO2MaxSample.newestFirst)
            mergedVO2Count = merged.count
            try await store.saveOutdoorVO2Samples(merged)
        }

        if persistDetectedProfile, delta.detectedAgeYears != nil || delta.detectedRestingHeartRateBPM != nil {
            var preferences = try await store.loadPreferences()
            let previous = preferences.profile
            preferences.profile.fillMissingMeasurements(age: delta.detectedAgeYears, restingHR: delta.detectedRestingHeartRateBPM)
            if preferences.profile != previous { try await store.savePreferences(preferences) }
        }

        // Commit HealthKit anchor strictly after all local updates succeeded.
        if let newAnchorData = delta.newAnchorData {
            try await store.saveHealthKitAnchor(newAnchorData)
        }

        var summary = HealthSyncExecutionSummary(
            reconciliation: reconciliation,
            refreshedWorkoutCount: refreshedWorkoutCount,
            mergedVO2MaxCount: mergedVO2Count,
            detectedAgeYears: delta.detectedAgeYears,
            detectedRestingHeartRateBPM: delta.detectedRestingHeartRateBPM,
            syncedAt: now
        )
        summary.sampleRefreshFailed = sampleRefreshFailed
        return summary
    }

    private static let deltaRetryDelays: [Duration] = [.milliseconds(1200)]
    private static let sampleRefreshRetryDelays: [Duration] = [.milliseconds(1000), .milliseconds(2000)]

    private static func readWithTemporaryRetry<T>(
        delays: [Duration],
        operation: () async throws -> T
    ) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await operation()
            } catch is TemporaryHealthReadError where attempt < delays.count {
                try await Task.sleep(for: delays[attempt])
                attempt += 1
            }
        }
    }
}

extension OutdoorVO2MaxSample {
    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
