import Foundation

public struct SessionMatchCandidate: Sendable, Equatable, Identifiable {
    public var id: UUID { treadmillSession.id }
    public let workout: HealthKitWorkoutRecord
    public let treadmillSession: TreadmillSessionRecord
    public let overlapSeconds: TimeInterval
    public let overlapRatio: Double
    public let startDeltaSeconds: TimeInterval
    public let endDeltaSeconds: TimeInterval
    public let gapSeconds: TimeInterval
    public let workoutPauseCount: Int
    public let workoutPauseSeconds: TimeInterval
    public let treadmillInterruptionCount: Int
    public let treadmillInterruptionSeconds: TimeInterval
    public let pauseDurationDeltaSeconds: TimeInterval
    public let warnings: [String]

    public var hasOverlap: Bool {
        overlapSeconds > 0
    }

    public init(
        workout: HealthKitWorkoutRecord,
        treadmillSession: TreadmillSessionRecord,
        overlapSeconds: TimeInterval,
        overlapRatio: Double,
        startDeltaSeconds: TimeInterval,
        endDeltaSeconds: TimeInterval,
        gapSeconds: TimeInterval,
        workoutPauseCount: Int,
        workoutPauseSeconds: TimeInterval,
        treadmillInterruptionCount: Int,
        treadmillInterruptionSeconds: TimeInterval,
        pauseDurationDeltaSeconds: TimeInterval,
        warnings: [String]
    ) {
        self.workout = workout
        self.treadmillSession = treadmillSession
        self.overlapSeconds = overlapSeconds
        self.overlapRatio = overlapRatio
        self.startDeltaSeconds = startDeltaSeconds
        self.endDeltaSeconds = endDeltaSeconds
        self.gapSeconds = gapSeconds
        self.workoutPauseCount = workoutPauseCount
        self.workoutPauseSeconds = workoutPauseSeconds
        self.treadmillInterruptionCount = treadmillInterruptionCount
        self.treadmillInterruptionSeconds = treadmillInterruptionSeconds
        self.pauseDurationDeltaSeconds = pauseDurationDeltaSeconds
        self.warnings = warnings
    }
}

/// Aligns HealthKit workouts and treadmill sessions purely from absolute timestamps and explicit user offsets.
/// Never shifts timestamps automatically to align HR peaks with speed peaks.
public enum SessionMatcher: Sendable {
    private static func gap(_ lhs: TimeIntervalWindow, _ rhs: TimeIntervalWindow) -> TimeInterval {
        max(0, max(lhs.start, rhs.start).timeIntervalSince(min(lhs.end, rhs.end)))
    }

    static func matchableSessionIDs(in sessions: [MatchedRunSession]) -> Set<UUID> {
        let treadmills = sessions.compactMap { session -> (UUID, TimeIntervalWindow)? in
            guard session.canMatchAsTreadmill, let treadmill = session.treadmillSession else { return nil }
            return (session.id, treadmill.window)
        }
        var ids = Set<UUID>()
        for session in sessions where session.isIndoorFootWorkout && session.treadmillSession == nil {
            guard let workout = session.healthKitWorkout else { continue }
            for (id, window) in treadmills where gap(workout.window, window) <= defaultGapTolerance {
                ids.insert(session.id)
                ids.insert(id)
            }
        }
        return ids
    }

    public static let minimumSharedMovingSeconds: TimeInterval = 1
    public static let defaultGapTolerance: TimeInterval = 300

    public static func findMatchCandidates(
        workout: HealthKitWorkoutRecord,
        treadmillSessions: [TreadmillSessionRecord],
        maxGapToleranceSeconds: TimeInterval = defaultGapTolerance
    ) -> [SessionMatchCandidate] {
        guard workout.indoorClassification == .confirmedIndoor, (workout.activity ?? .running).supportsTreadmill else { return [] }
        let tolerance = max(0, maxGapToleranceSeconds)
        let workoutWindow = workout.window
        let workoutPauses = clampedMergedWindows(workout.pauseIntervals, inside: workoutWindow)
        let workoutPauseSeconds = workoutPauses.reduce(0.0) { $0 + $1.duration }

        var candidates: [SessionMatchCandidate] = []

        for treadmill in treadmillSessions where treadmill.manualEntry?.isOutdoor != true {
            let treadmillWindow = treadmill.window
            let overlapSeconds = workoutWindow.overlapDuration(with: treadmillWindow)
            let gapSeconds = gap(workoutWindow, treadmillWindow)
            guard gapSeconds <= tolerance else { continue }

            let maxDuration = max(workoutWindow.duration, treadmillWindow.duration)
            let overlapRatio = maxDuration > 0 ? overlapSeconds / maxDuration : 0
            let startDeltaSeconds = treadmillWindow.start.timeIntervalSince(workoutWindow.start)
            let endDeltaSeconds = treadmillWindow.end.timeIntervalSince(workoutWindow.end)

            let treadmillInterruptions = clampedMergedWindows(
                treadmill.interruptionIntervals,
                inside: treadmillWindow
            )
            let treadmillInterruptionSeconds = treadmillInterruptions.reduce(0.0) { $0 + $1.duration }
            let pauseDurationDeltaSeconds = treadmillInterruptionSeconds - workoutPauseSeconds

            let warnings = buildWarnings(
                workout: workout,
                treadmill: treadmill,
                overlapSeconds: overlapSeconds,
                overlapRatio: overlapRatio,
                gapSeconds: gapSeconds,
                startDeltaSeconds: startDeltaSeconds,
                endDeltaSeconds: endDeltaSeconds,
                workoutPauseCount: workoutPauses.count,
                workoutPauseSeconds: workoutPauseSeconds,
                treadmillInterruptionCount: treadmillInterruptions.count,
                treadmillInterruptionSeconds: treadmillInterruptionSeconds,
                pauseDurationDeltaSeconds: pauseDurationDeltaSeconds
            )

            candidates.append(
                SessionMatchCandidate(
                    workout: workout,
                    treadmillSession: treadmill,
                    overlapSeconds: overlapSeconds,
                    overlapRatio: overlapRatio,
                    startDeltaSeconds: startDeltaSeconds,
                    endDeltaSeconds: endDeltaSeconds,
                    gapSeconds: gapSeconds,
                    workoutPauseCount: workoutPauses.count,
                    workoutPauseSeconds: workoutPauseSeconds,
                    treadmillInterruptionCount: treadmillInterruptions.count,
                    treadmillInterruptionSeconds: treadmillInterruptionSeconds,
                    pauseDurationDeltaSeconds: pauseDurationDeltaSeconds,
                    warnings: warnings
                )
            )
        }

        return candidates.sorted { lhs, rhs in
            if abs(lhs.overlapRatio - rhs.overlapRatio) > 1e-6 {
                return lhs.overlapRatio > rhs.overlapRatio
            }
            if abs(lhs.overlapSeconds - rhs.overlapSeconds) > 1e-6 {
                return lhs.overlapSeconds > rhs.overlapSeconds
            }
            if abs(lhs.gapSeconds - rhs.gapSeconds) > 1e-6 {
                return lhs.gapSeconds < rhs.gapSeconds
            }
            let lhsStartErr = abs(lhs.startDeltaSeconds)
            let rhsStartErr = abs(rhs.startDeltaSeconds)
            if abs(lhsStartErr - rhsStartErr) > 1e-6 {
                return lhsStartErr < rhsStartErr
            }
            if lhs.treadmillSession.startDate != rhs.treadmillSession.startDate {
                return lhs.treadmillSession.startDate < rhs.treadmillSession.startDate
            }
            return lhs.treadmillSession.id.uuidString < rhs.treadmillSession.id.uuidString
        }
    }

    /// Confirms a user-reviewed match while retaining both unmodified source records and any explicit clock offset.
    ///
    /// `clockOffsetSeconds` shifts treadmill timestamps into the Watch/HealthKit clock frame
    /// (`adjustedTreadmill = originalTreadmill + clockOffsetSeconds`).
    public static func confirmMatch(
        workout: HealthKitWorkoutRecord,
        treadmill: TreadmillSessionRecord,
        clockOffsetSeconds: TimeInterval = 0,
        confirmedAt: Date = Date()
    ) -> MatchedRunSession {
        let movingIntervals = computeMatchedMovingIntervals(
            workoutWindow: workout.window,
            pauseIntervals: workout.pauseIntervals,
            treadmillWindow: treadmill.window,
            treadmillInterruptions: treadmill.interruptionIntervals,
            clockOffsetSeconds: clockOffsetSeconds
        )

        let adjustedTreadmillWindow = TimeIntervalWindow(
            start: treadmill.window.start.addingTimeInterval(clockOffsetSeconds),
            end: treadmill.window.end.addingTimeInterval(clockOffsetSeconds)
        )
        let overlapSeconds = workout.window.overlapDuration(with: adjustedTreadmillWindow)
        let maxDuration = max(workout.window.duration, adjustedTreadmillWindow.duration)
        let overlapRatio = maxDuration > 0 ? overlapSeconds / maxDuration : 0

        let gapSeconds = gap(workout.window, adjustedTreadmillWindow)

        let workoutPauses = clampedMergedWindows(workout.pauseIntervals, inside: workout.window)
        let workoutPauseSeconds = workoutPauses.reduce(0.0) { $0 + $1.duration }
        let adjustedInterruptions = treadmill.interruptionIntervals.map {
            TimeIntervalWindow(
                start: $0.start.addingTimeInterval(clockOffsetSeconds),
                end: $0.end.addingTimeInterval(clockOffsetSeconds)
            )
        }
        let mergedInterruptions = clampedMergedWindows(adjustedInterruptions, inside: adjustedTreadmillWindow)
        let treadmillInterruptionSeconds = mergedInterruptions.reduce(0.0) { $0 + $1.duration }

        var warnings = buildWarnings(
            workout: workout,
            treadmill: treadmill,
            overlapSeconds: overlapSeconds,
            overlapRatio: overlapRatio,
            gapSeconds: gapSeconds,
            startDeltaSeconds: adjustedTreadmillWindow.start.timeIntervalSince(workout.window.start),
            endDeltaSeconds: adjustedTreadmillWindow.end.timeIntervalSince(workout.window.end),
            workoutPauseCount: workoutPauses.count,
            workoutPauseSeconds: workoutPauseSeconds,
            treadmillInterruptionCount: mergedInterruptions.count,
            treadmillInterruptionSeconds: treadmillInterruptionSeconds,
            pauseDurationDeltaSeconds: treadmillInterruptionSeconds - workoutPauseSeconds
        )

        if abs(clockOffsetSeconds) > 1e-6 {
            warnings.append(
                "Applied explicit user clock offset of \(RunLabFormatting.formatSignedDurationDelta(seconds: clockOffsetSeconds)); original device timestamps retained."
            )
        }
        if movingIntervals.isEmpty {
            warnings.append("No shared moving time remains after subtracting pauses and interruptions.")
        }

        let metadata = SessionMatchMetadata(
            overlapSeconds: overlapSeconds,
            overlapRatio: overlapRatio,
            clockOffsetSeconds: clockOffsetSeconds,
            userConfirmed: true,
            confirmedAt: confirmedAt,
            matchedMovingIntervals: movingIntervals,
            warnings: warnings
        )

        return MatchedRunSession(
            title: "Indoor " + (workout.activity ?? .running).name,
            healthKitWorkout: workout,
            treadmillSession: treadmill,
            matchMetadata: metadata,
            isDemo: treadmill.captureMode == .syntheticDemo,
            createdAt: confirmedAt,
            updatedAt: confirmedAt
        )
    }

    /// Returns the disjoint moving intervals shared between the Watch workout window and the
    /// offset-adjusted treadmill window after removing both workout pauses and treadmill interruptions.
    ///
    /// `clockOffsetSeconds` shifts treadmill timestamps into the Watch/HealthKit clock frame
    /// (`adjustedTreadmill = originalTreadmill + clockOffsetSeconds`).
    public static func computeMatchedMovingIntervals(
        workoutWindow: TimeIntervalWindow,
        pauseIntervals: [TimeIntervalWindow],
        treadmillWindow: TimeIntervalWindow,
        treadmillInterruptions: [TimeIntervalWindow],
        clockOffsetSeconds: TimeInterval = 0
    ) -> [TimeIntervalWindow] {
        let adjustedTreadmillWindow = TimeIntervalWindow(
            start: treadmillWindow.start.addingTimeInterval(clockOffsetSeconds),
            end: treadmillWindow.end.addingTimeInterval(clockOffsetSeconds)
        )

        let overlapStart = max(workoutWindow.start, adjustedTreadmillWindow.start)
        let overlapEnd = min(workoutWindow.end, adjustedTreadmillWindow.end)
        guard overlapEnd > overlapStart else {
            return []
        }

        let intersection = TimeIntervalWindow(start: overlapStart, end: overlapEnd)
        let adjustedInterruptions = treadmillInterruptions.map {
            TimeIntervalWindow(
                start: $0.start.addingTimeInterval(clockOffsetSeconds),
                end: $0.end.addingTimeInterval(clockOffsetSeconds)
            )
        }

        return SourceDeduplicator.subtractWindows(
            from: [intersection],
            removing: pauseIntervals + adjustedInterruptions
        )
    }

    private static func clampedMergedWindows(
        _ windows: [TimeIntervalWindow],
        inside bounds: TimeIntervalWindow
    ) -> [TimeIntervalWindow] {
        let clamped = windows.compactMap { window -> TimeIntervalWindow? in
            let start = max(window.start, bounds.start)
            let end = min(window.end, bounds.end)
            guard end > start else { return nil }
            return TimeIntervalWindow(start: start, end: end)
        }
        return SourceDeduplicator.mergedWindows(clamped)
    }

    private static func buildWarnings(
        workout: HealthKitWorkoutRecord,
        treadmill: TreadmillSessionRecord,
        overlapSeconds: TimeInterval,
        overlapRatio: Double,
        gapSeconds: TimeInterval,
        startDeltaSeconds: TimeInterval,
        endDeltaSeconds: TimeInterval,
        workoutPauseCount: Int,
        workoutPauseSeconds: TimeInterval,
        treadmillInterruptionCount: Int,
        treadmillInterruptionSeconds: TimeInterval,
        pauseDurationDeltaSeconds: TimeInterval
    ) -> [String] {
        var warnings: [String] = []

        if overlapSeconds <= 0 {
            warnings.append(
                "No direct timestamp overlap (gap of \(RunLabFormatting.formatDuration(seconds: gapSeconds))). Confirm clock alignment before matching."
            )
        } else if overlapRatio < 0.7 {
            let pct = Int((overlapRatio * 100.0).rounded())
            warnings.append("Partial timestamp overlap (\(pct)%). Review start and end alignment.")
        }

        if abs(startDeltaSeconds) > 30 {
            warnings.append(
                "Start times differ by \(RunLabFormatting.formatSignedDurationDelta(seconds: startDeltaSeconds)) (treadmill − Watch)."
            )
        }
        if abs(endDeltaSeconds) > 30 {
            warnings.append(
                "End times differ by \(RunLabFormatting.formatSignedDurationDelta(seconds: endDeltaSeconds)) (treadmill − Watch)."
            )
        }

        if workoutPauseCount != treadmillInterruptionCount || abs(pauseDurationDeltaSeconds) > 15 {
            warnings.append(
                "Pause mismatch: Watch recorded \(workoutPauseCount) pause(s) (\(RunLabFormatting.formatDuration(seconds: workoutPauseSeconds))), treadmill recorded \(treadmillInterruptionCount) interruption(s) (\(RunLabFormatting.formatDuration(seconds: treadmillInterruptionSeconds)))."
            )
        }

        if workout.indoorClassification == .ambiguousNeedsReview {
            warnings.append("Workout indoor status is ambiguous in HealthKit; confirm it was recorded indoors.")
        }

        if treadmill.captureMode == .manualConsole {
            warnings.append("Manual console entry has no timestamped stream; matching uses session boundaries.")
        } else if treadmill.captureMode == .syntheticDemo {
            warnings.append("Synthetic demo treadmill session.")
        }

        return warnings
    }
}
