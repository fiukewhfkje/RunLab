import Foundation
import Observation

public enum AppNoticeTone: String, Sendable, Equatable {
    case info
    case syncing
    case warning
    case error
    case success
}

public struct AppStatusNotice: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let tone: AppNoticeTone
    public let message: String
    public let detail: String?

    public init(id: UUID = UUID(), tone: AppNoticeTone, message: String, detail: String? = nil) {
        self.id = id
        self.tone = tone
        self.message = message
        self.detail = detail
    }
}

@Observable
@MainActor
public final class RunLabAppStore {
    public static let currentHealthHistoryBackfillVersion = 2

    public private(set) var preferences: AppPreferences = AppPreferences()
    public private(set) var realSessions: [MatchedRunSession] = [] {
        didSet { analyticsJobs[false] = nil }
    }
    public private(set) var demoSessions: [MatchedRunSession] = [] {
        didSet { analyticsJobs[true] = nil }
    }
    public private(set) var realOutdoorVO2Samples: [OutdoorVO2MaxSample] = []
    public private(set) var demoOutdoorVO2Samples: [OutdoorVO2MaxSample] = []
    public private(set) var demoProfile: UserPhysiologyProfile = UserPhysiologyProfile(ageYears: 17, restingHeartRateBPM: 54)

    public private(set) var analysisBySessionID: [UUID: WorkoutAnalysisSnapshot] = [:]
    private var effectiveVO2BySessionID: [UUID: MetricAvailability<VO2MaxEstimate>] = [:]
    private var matchableSessionIDs: Set<UUID> = []
    public private(set) var longitudinalVO2Max: MetricAvailability<VO2MaxEstimate> = .unavailable(
        reason: "No workouts loaded yet.",
        guidance: nil,
        methodVersion: MethodVersion.vo2SubmaxLinear
    )
    public private(set) var racePredictions: MetricAvailability<RacePredictionSet> = .unavailable(
        reason: "No workouts loaded yet.",
        guidance: nil,
        methodVersion: MethodVersion.racePredictionRiegelEffort
    )
    public private(set) var deviceAgreementSummary: MetricAvailability<DeviceAgreementSummary> = .unavailable(
        reason: "No matched Watch and treadmill runs yet.",
        guidance: nil,
        methodVersion: MethodVersion.deviceAgreementBlandAltman
    )
    public var runScope: RunScope = .all
    private var statsByScope: [RunScope: RunningStatsSummary] = [:]
    public var runningStats: RunningStatsSummary { statsByScope[runScope] ?? RunningStatsSummary() }
    public var selectedRuns: [MatchedRunSession] { activeSessions.filter(runScope.includes) }

    public private(set) var healthAuthState: HealthAuthorizationState = .notRequested
    public private(set) var isSyncingHealth: Bool = false
    public private(set) var lastHealthSyncAt: Date?
    public private(set) var indoorVO2ExportStatus: IndoorVO2ExportStatus = .idle
    public private(set) var lastIndoorVO2ExportAt: Date?
    public private(set) var isExportingIndoorVO2: Bool = false
    @ObservationIgnored private var vo2ExportGeneration = 0
    @ObservationIgnored private var activeVO2ExportCount = 0
    public private(set) var statusNotice: AppStatusNotice?
    public private(set) var reconciliationNotices: [HealthReconciliationNotice] = []
    public private(set) var storageSummary: LocalStorageSummary?
    public private(set) var hiddenHealthKitWorkoutCount: Int = 0
    public private(set) var hasLoaded: Bool = false

    private let store: any SessionStoreProtocol
    private let healthService: any HealthKitServiceProtocol
    private let csvExporter: CSVExporter
    private let demoGenerator: DemoDatasetGenerator
    private let nowProvider: @Sendable () -> Date

    public init(
        store: any SessionStoreProtocol,
        healthService: any HealthKitServiceProtocol,
        csvExporter: CSVExporter = CSVExporter(),
        demoGenerator: DemoDatasetGenerator = DemoDatasetGenerator(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.healthService = healthService
        self.csvExporter = csvExporter
        self.demoGenerator = demoGenerator
        self.nowProvider = nowProvider
        self.healthAuthState = healthService.isHealthDataAvailable ? .notRequested : .notAvailableOnDevice
    }

    public var isDemoMode: Bool {
        preferences.isDemoModeEnabled
    }

    public var activeSessions: [MatchedRunSession] {
        isDemoMode ? demoSessions : realSessions
    }

    public var activeOutdoorVO2Samples: [OutdoorVO2MaxSample] {
        isDemoMode ? demoOutdoorVO2Samples : realOutdoorVO2Samples
    }

    public var activeProfile: UserPhysiologyProfile {
        if isDemoMode {
            return preferences.profile.resolvedMaxHeartRate() != nil ? preferences.profile : demoProfile
        }
        return preferences.profile
    }

    public var runningSessions: [MatchedRunSession] { activeSessions.filter(\.isRun) }
    public var indoorRuns: [MatchedRunSession] { activeSessions.filter(\.isIndoorRun) }

    public var latestSession: MatchedRunSession? {
        activeSessions.first
    }

    public var unmatchedHealthWorkouts: [MatchedRunSession] {
        activeSessions.filter { $0.isIndoorFootWorkout && $0.healthKitWorkout != nil && $0.treadmillSession == nil }
    }

    public var unmatchedTreadmillSessions: [MatchedRunSession] {
        activeSessions.filter { $0.treadmillSession != nil && $0.healthKitWorkout == nil }
    }

    public var ambiguousWorkouts: [MatchedRunSession] {
        activeSessions.filter { $0.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview }
    }

    public func session(byID id: UUID) -> MatchedRunSession? {
        activeSessions.first { $0.id == id }
    }

    public func analysis(for sessionID: UUID) -> WorkoutAnalysisSnapshot? {
        guard var snapshot = analysisBySessionID[sessionID] else { return nil }
        if snapshot.synchronizedTrace.isEmpty, let session = session(byID: sessionID) {
            snapshot.synchronizedTrace = WorkoutAnalyzer.synchronizedTrace(session: session)
        }
        return snapshot
    }

    public func effectiveVO2Max(for sessionID: UUID) -> MetricAvailability<VO2MaxEstimate> {
        if let cached = effectiveVO2BySessionID[sessionID] { return cached }
        guard let session = session(byID: sessionID) else {
            return .unavailable(reason: "Session unavailable.", guidance: nil, methodVersion: MethodVersion.vo2SubmaxLinear)
        }
        return VO2MaxEstimator.estimateSingleRun(session: session, profile: activeProfile)
    }

    public func hasMatchCandidates(for sessionID: UUID) -> Bool {
        matchableSessionIDs.contains(sessionID)
    }

    private func reloadRealData() async throws {
        let outdoorSamples = try await store.loadOutdoorVO2Samples()
        let sessions = try await store.loadAllSessions()
        let hiddenIDs = try await store.loadHiddenHealthKitWorkoutIDs()
        realSessions = sessions.filter { session in
            guard !session.isDemo else { return false }
            guard let workout = session.healthKitWorkout else { return true }
            return !hiddenIDs.contains(workout.id)
        }.sorted(by: MatchedRunSession.newestFirst)
        realOutdoorVO2Samples = outdoorSamples.sorted(by: OutdoorVO2MaxSample.newestFirst)
        hiddenHealthKitWorkoutCount = hiddenIDs.count
    }

    public func bootstrap() async {
        csvExporter.sweepOrphanedTemporaryExports()
        do {
            preferences = try await store.loadPreferences()
            try await reloadRealData()
            if preferences.isDemoModeEnabled {
                populateDemoCohortIfNeeded()
            }
            await refreshStorageSummary()
            await recomputeAnalytics()
            hasLoaded = true
        } catch {
            statusNotice = AppStatusNotice(
                tone: .error,
                message: "Could not load local data.",
                detail: error.localizedDescription
            )
            hasLoaded = true
        }
    }

    public func requestHealthAccessAndSync() async {
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            statusNotice = AppStatusNotice(
                tone: .warning,
                message: "Apple Health is unavailable on this device.",
                detail: "You can still record Bluetooth FTMS treadmill sessions or log manual run totals."
            )
            return
        }

        do {
            statusNotice = AppStatusNotice(tone: .syncing, message: "Requesting Apple Health access…")
            healthAuthState = try await healthService.requestReadAuthorization()
            guard healthAuthState == .requested else {
                statusNotice = AppStatusNotice(tone: .error, message: "Apple Health authorization failed.")
                return
            }
            await syncHealthKit(forceFullRefresh: true)
        } catch {
            healthAuthState = .failed
            statusNotice = AppStatusNotice(
                tone: .error,
                message: "Apple Health authorization failed.",
                detail: error.localizedDescription
            )
        }
    }

    @ObservationIgnored private var syncWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var pendingHealthSync = false
    @ObservationIgnored private var pendingFullRefresh = false
    @ObservationIgnored private var restoredWorkoutIDs: Set<UUID>?
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var hiddenIDMutationTail: Task<Void, Never>?

    public func markHealthAuthorizationAlreadyRequested() {
        if healthAuthState == .notRequested { healthAuthState = .requested }
    }

    private var needsHealthHistoryBackfill: Bool {
        preferences.healthHistoryBackfillVersion < Self.currentHealthHistoryBackfillVersion
    }

    public func syncIfStale(minimumInterval: TimeInterval = 60) async {
        guard !isDemoMode, !isSyncingHealth, healthService.isHealthDataAvailable,
              healthAuthState == .requested else { return }
        if !needsHealthHistoryBackfill,
           let lastHealthSyncAt, (0..<max(0, minimumInterval)).contains(nowProvider().timeIntervalSince(lastHealthSyncAt)) {
            await exportIndoorVO2ToHealthIfEnabled()
        } else {
            await syncHealthKit(forceFullRefresh: false)
        }
    }

    public func processWorkoutDelivery() async {
        await syncHealthKit()
        if isSyncingHealth {
            await withCheckedContinuation { syncWaiters.append($0) }
        }
    }

    public func syncHealthKit(forceFullRefresh: Bool = false) async {
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            return
        }
        if isSyncingHealth {
            pendingHealthSync = true
            pendingFullRefresh = pendingFullRefresh || forceFullRefresh
            return
        }

        isSyncingHealth = true
        defer {
            isSyncingHealth = false
            for waiter in syncWaiters { waiter.resume() }
            syncWaiters.removeAll()
        }
        var fullRefresh = forceFullRefresh
        repeat {
            pendingHealthSync = false
            pendingFullRefresh = false
            let succeeded = await runHealthSync(forceFullRefresh: fullRefresh)
            if fullRefresh && isRestoring {
                restoredWorkoutIDs = succeeded ? Set<UUID>(reconciliationNotices.compactMap { notice in
                    guard notice.kind == .workoutAdded || notice.kind == .workoutUpdated else { return nil }
                    return notice.workoutID
                }) : nil
            }
            fullRefresh = pendingFullRefresh
        } while pendingHealthSync
    }

    private func runHealthSync(forceFullRefresh: Bool) async -> Bool {
        let effectiveFullRefresh = forceFullRefresh || needsHealthHistoryBackfill
        do {
            let summary = try await HealthSyncCoordinator.performSync(
                healthService: healthService,
                store: store,
                forceFullRefresh: effectiveFullRefresh,
                now: nowProvider()
            )
            try await reloadRealData()
            try await linkIndoorWalks()
            lastHealthSyncAt = summary.syncedAt
            reconciliationNotices = summary.reconciliation.notices
            markHealthAuthorizationAlreadyRequested()

            let saved = await savePreferences { updated in
                updated.profile.fillMissingMeasurements(age: summary.detectedAgeYears,
                                                        restingHR: summary.detectedRestingHeartRateBPM)
                if effectiveFullRefresh && updated.healthHistoryBackfillVersion < Self.currentHealthHistoryBackfillVersion {
                    updated.healthHistoryBackfillVersion = Self.currentHealthHistoryBackfillVersion
                }
            }

            await refreshStorageSummary()
            await recomputeAnalytics()

            guard saved else { return false }
            let unlinked = summary.reconciliation.unlinkedSessionIDs.count

            if summary.sampleRefreshFailed {
                statusNotice = AppStatusNotice(tone: .warning, message: "Some workout details could not refresh.",
                    detail: "Saved readings were kept. RunLab will retry on the next sync.")
            } else if unlinked > 0 {
                statusNotice = AppStatusNotice(
                    tone: .warning,
                    message: "Apple Health workout deleted; local treadmill data preserved.",
                    detail: "\(unlinked) matched session(s) kept their local treadmill record."
                )
            } else if realSessions.isEmpty && !isDemoMode {
                statusNotice = AppStatusNotice(
                    tone: .info,
                    message: "No workouts returned from Apple Health.",
                    detail: "Because Apple Health hides denied permissions as empty results, verify RunLab's read access in the Health app if you expected workouts."
                )
            } else {
                statusNotice = nil
            }
            return true
        } catch {
            statusNotice = AppStatusNotice(
                tone: .error,
                message: "Apple Health sync failed.",
                detail: error.localizedDescription
            )
            return false
        }
    }

    @ObservationIgnored private var preferenceSaveTail: Task<Bool, Never>?

    private func savePreferences(_ change: @escaping @MainActor (inout AppPreferences) -> Void) async -> Bool {
        let previous = preferenceSaveTail
        let task = Task { @MainActor in
            _ = await previous?.value
            var updated = preferences
            change(&updated)
            guard updated != preferences else { return true }
            do {
                try await store.savePreferences(updated)
                preferences = updated
                return true
            } catch {
                statusNotice = AppStatusNotice(tone: .error, message: "Could not save settings.", detail: error.localizedDescription)
                return false
            }
        }
        preferenceSaveTail = task
        return await task.value
    }

    public func toggleDemoMode(_ enabled: Bool) async {
        guard await savePreferences({ $0.isDemoModeEnabled = enabled }) else { return }
        if enabled {
            populateDemoCohortIfNeeded()
        }
        await recomputeAnalytics()
    }

    public func resetDemoData() {
        populateDemoCohort()
        Task { await recomputeAnalytics() }
    }

    public func updateUnits(_ units: UnitPreference) async {
        guard await savePreferences({ $0.units = units }) else { return }
        await recomputeAnalytics()
    }

    public func updateAppearance(_ appearance: AppearancePreference) async {
        _ = await savePreferences { $0.appearance = appearance }
    }

    public func updateSyncIndoorVO2ToHealth(_ enabled: Bool) async {
        guard await savePreferences({ $0.syncIndoorVO2ToHealth = enabled }) else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .failed(
                message: "Could not save VO₂ sync preference.",
                at: nowProvider()
            )
            return
        }
        if enabled {
            guard healthService.isHealthDataAvailable else {
                healthAuthState = .notAvailableOnDevice
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = .healthDataUnavailable
                return
            }
            guard !isDemoMode else {
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = .demoMode
                return
            }
            do {
                healthAuthState = try await healthService.requestReadAuthorization()
            } catch {
                healthAuthState = .failed
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = .failed(
                    message: "Apple Health authorization failed.",
                    at: nowProvider()
                )
                return
            }
            guard healthAuthState == .requested else {
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = healthAuthState == .notAvailableOnDevice
                    ? .healthDataUnavailable
                    : .failed(message: "Apple Health authorization failed.", at: nowProvider())
                return
            }
            await exportIndoorVO2ToHealthIfEnabled()
        } else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .disabled
        }
    }

    public func retryIndoorVO2Export() async {
        guard !isExportingIndoorVO2 else { return }
        guard !isDemoMode else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .demoMode
            return
        }
        guard preferences.syncIndoorVO2ToHealth else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .disabled
            return
        }
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .healthDataUnavailable
            return
        }
        if healthAuthState != .requested || indoorVO2ExportStatus == .writePermissionNotDetermined {
            do {
                healthAuthState = try await healthService.requestReadAuthorization()
            } catch {
                healthAuthState = .failed
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = .failed(
                    message: "Apple Health authorization failed.",
                    at: nowProvider()
                )
                return
            }
            guard healthAuthState == .requested else {
                vo2ExportGeneration += 1
                indoorVO2ExportStatus = healthAuthState == .notAvailableOnDevice
                    ? .healthDataUnavailable
                    : .failed(message: "Apple Health authorization failed.", at: nowProvider())
                return
            }
        }
        if let job = analyticsJobs[false], job.id == publishedAnalyticsJobID, job.key.profile == preferences.profile {
            await exportIndoorVO2ToHealthIfEnabled()
        } else {
            await recomputeAnalytics()
        }
    }

    public func updateProfile(_ profile: UserPhysiologyProfile) async {
        guard await savePreferences({ $0.profile = profile }) else { return }
        await recomputeAnalytics()
    }

    public func dismissStatusNotice() {
        statusNotice = nil
    }

    public func saveManualConsoleEntry(
        forSessionID sessionID: UUID? = nil,
        title: String,
        startDate: Date,
        durationSeconds: TimeInterval,
        entry: ManualConsoleEntry,
        activity: WorkoutActivity = .running,
        notes: String? = nil
    ) async throws -> MatchedRunSession {
        let now = nowProvider()
        let clampedDuration = max(60, durationSeconds)
        guard activity.supportsTreadmill else { throw LocalStoreError.writeFailed("Choose Run or Walk.") }
        var treadmillRecord = TreadmillSessionRecord(
            startDate: startDate,
            endDate: startDate.addingTimeInterval(clampedDuration),
            captureMode: .manualConsole,
            machineLabel: entry.machineLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? entry.machineLabel!.trimmingCharacters(in: .whitespacesAndNewlines)
                : (preferences.profile.preferredTreadmillLabel ?? "Manual Run"),
            manualEntry: entry,
            totalDistanceMeters: entry.totalDistanceMeters,
            totalDistanceProvenance: .manualInput
        )

        treadmillRecord.activity = activity
        var updated: MatchedRunSession
        if let sessionID {
            guard var existing = session(byID: sessionID), existing.isIndoorFootWorkout else {
                throw LocalStoreError.writeFailed("Session no longer exists.")
            }
            if let treadmill = existing.treadmillSession, treadmill.manualEntry == nil {
                throw LocalStoreError.writeFailed("Manual totals cannot replace recorded telemetry.")
            }
            treadmillRecord.activity = existing.activity
            existing.treadmillSession = treadmillRecord
            existing.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? existing.title : title
            if let notes { existing.notes = notes.isEmpty ? nil : notes }
            if let hk = existing.healthKitWorkout {
                let matched = SessionMatcher.confirmMatch(
                    workout: hk,
                    treadmill: treadmillRecord,
                    clockOffsetSeconds: 0,
                    confirmedAt: now
                )
                try validateMovingTime(matched)
                existing.matchMetadata = matched.matchMetadata
            }
            existing.updatedAt = now
            updated = existing
        } else {
            updated = MatchedRunSession(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Manual Treadmill \(activity.name)" : title,
                notes: notes?.isEmpty == true ? nil : notes,
                treadmillSession: treadmillRecord,
                isDemo: isDemoMode,
                createdAt: now,
                updatedAt: now
            )
        }

        try await upsertSession(updated)
        return updated
    }

    public func saveRecordedTreadmillSession(
        _ record: TreadmillSessionRecord,
        title: String = "Treadmill Session",
        notes: String? = nil
    ) async throws -> MatchedRunSession {
        if record.captureMode == .syntheticDemo && !isDemoMode {
            throw LocalStoreError.demoSessionRejected
        }
        let now = nowProvider()
        let session = MatchedRunSession(
            title: title,
            notes: notes,
            treadmillSession: record,
            isDemo: isDemoMode || record.captureMode == .syntheticDemo,
            createdAt: now,
            updatedAt: now
        )
        if !session.isDemo, let existing = realSessions.first(where: { $0.treadmillSession?.id == record.id }) {
            try await linkIndoorWalks()
            return realSessions.first { $0.treadmillSession?.id == record.id } ?? existing
        }
        try await upsertSession(session)
        try await linkIndoorWalks()
        return activeSessions.first { $0.treadmillSession?.id == record.id } ?? session
    }

    private func linkIndoorWalks() async throws {
        guard !isDemoMode else { return }
        let linked = Set(realSessions.filter(\.isMatched).compactMap { $0.treadmillSession?.id })
        for session in unmatchedTreadmillSessions {
            if let id = session.treadmillSession?.id, linked.contains(id) {
                try await deleteSession(id: session.id, demo: false, hideHealthKitWorkout: false)
            }
        }
        let belts = unmatchedTreadmillSessions.filter { $0.treadmillSession?.captureMode == .ftmsLive }
        guard !belts.isEmpty else { return }
        let watches = unmatchedHealthWorkouts
        func overlaps(_ watch: MatchedRunSession, _ belt: MatchedRunSession) -> Bool {
            guard let a = watch.healthKitWorkout?.window, let b = belt.treadmillSession?.window else { return false }
            return a.overlapDuration(with: b) > 0
        }
        for belt in belts {
            let matches = watches.filter { overlaps($0, belt) }
            guard matches.count == 1, let watch = matches.first, watch.activity == .walking,
                  belts.filter({ overlaps(watch, $0) }).count == 1,
                  let a = watch.healthKitWorkout?.window, let b = belt.treadmillSession?.window,
                  min(a.duration, b.duration) >= 60, a.overlapDuration(with: b) >= 0.95 * max(a.duration, b.duration),
                  abs(a.start.timeIntervalSince(b.start)) <= 30, abs(a.end.timeIntervalSince(b.end)) <= 30 else { continue }
            _ = try await mergeSession(workoutSessionID: watch.id, treadmillSessionID: belt.id,
                                       clockOffsetSeconds: 0, userConfirmed: false)
        }
    }

    public func matchCandidates(for session: MatchedRunSession) -> [SessionMatchCandidate] {
        if let workout = session.healthKitWorkout, session.treadmillSession == nil {
            let candidates = unmatchedTreadmillSessions.compactMap(\.treadmillSession)
            return SessionMatcher.findMatchCandidates(workout: workout, treadmillSessions: candidates)
        }
        if let treadmill = session.treadmillSession, session.healthKitWorkout == nil {
            return unmatchedHealthWorkouts
                .compactMap(\.healthKitWorkout)
                .flatMap { SessionMatcher.findMatchCandidates(workout: $0, treadmillSessions: [treadmill]) }
                .sorted { lhs, rhs in
                    if lhs.overlapRatio != rhs.overlapRatio { return lhs.overlapRatio > rhs.overlapRatio }
                    if lhs.overlapSeconds != rhs.overlapSeconds { return lhs.overlapSeconds > rhs.overlapSeconds }
                    return lhs.workout.id.uuidString < rhs.workout.id.uuidString
                }
        }
        return []
    }

    public func confirmSessionMatch(
        workoutSessionID: UUID,
        treadmillSessionID: UUID,
        clockOffsetSeconds: TimeInterval = 0
    ) async throws -> MatchedRunSession {
        try await mergeSession(workoutSessionID: workoutSessionID, treadmillSessionID: treadmillSessionID,
                               clockOffsetSeconds: clockOffsetSeconds, userConfirmed: true)
    }

    private func validateMovingTime(_ session: MatchedRunSession) throws {
        let seconds = session.matchMetadata?.matchedMovingIntervals.reduce(0.0) { $0 + $1.duration } ?? 0
        guard seconds >= SessionMatcher.minimumSharedMovingSeconds else {
            throw LocalStoreError.writeFailed("Matching requires at least one shared second after pauses and treadmill stops.")
        }
    }

    private func mergeSession(workoutSessionID: UUID, treadmillSessionID: UUID,
                              clockOffsetSeconds: TimeInterval, userConfirmed: Bool) async throws -> MatchedRunSession {
        guard let workoutSession = session(byID: workoutSessionID),
              workoutSession.isIndoorFootWorkout, workoutSession.treadmillSession == nil,
              let workout = workoutSession.healthKitWorkout,
              let treadmillSessionWrapper = session(byID: treadmillSessionID),
              treadmillSessionWrapper.healthKitWorkout == nil,
              workoutSession.isDemo == treadmillSessionWrapper.isDemo,
              let treadmill = treadmillSessionWrapper.treadmillSession
        else {
            throw LocalStoreError.writeFailed("Matching sessions could not be found.")
        }

        let now = nowProvider()
        var merged = SessionMatcher.confirmMatch(
            workout: workout,
            treadmill: treadmill,
            clockOffsetSeconds: clockOffsetSeconds,
            confirmedAt: now
        )
        if userConfirmed {
            try validateMovingTime(merged)
        } else {
            merged.matchMetadata?.userConfirmed = false
            merged.matchMetadata?.confirmedAt = nil
            guard merged.matchMetadata?.matchedMovingIntervals.isEmpty == false else { return treadmillSessionWrapper }
        }
        merged.id = workoutSession.id
        merged.treadmillSession?.activity = workoutSession.activity
        merged.title = workoutSession.title == "Indoor Run" && treadmillSessionWrapper.activity == .running
            ? treadmillSessionWrapper.title : workoutSession.title
        merged.notes = workoutSession.notes ?? treadmillSessionWrapper.notes
        merged.isDemo = workoutSession.isDemo
        merged.createdAt = min(workoutSession.createdAt, treadmillSessionWrapper.createdAt)
        merged.updatedAt = now

        try await upsertSession(merged)
        if treadmillSessionWrapper.id != merged.id {
            try await deleteSession(id: treadmillSessionWrapper.id, demo: merged.isDemo, hideHealthKitWorkout: false)
        }
        return merged
    }

    public func confirmAmbiguousIndoorWorkout(sessionID: UUID, isIndoor: Bool) async throws {
        guard var existing = session(byID: sessionID), var hk = existing.healthKitWorkout else { return }
        guard hk.indoorClassification == .ambiguousNeedsReview, existing.activity.supportsTreadmill else { return }
        hk.indoorClassification = isIndoor ? .confirmedIndoor : .confirmedOutdoor
        existing.healthKitWorkout = hk
        if existing.title.contains("Needs Indoor Review") { existing.title = existing.activityTitle }
        existing.updatedAt = nowProvider()
        try await upsertSession(existing)
    }

    public func deleteSession(id: UUID) async throws {
        try await deleteSession(id: id, demo: isDemoMode, hideHealthKitWorkout: true)
    }

    private func deleteSession(id: UUID, demo: Bool, hideHealthKitWorkout: Bool) async throws {
        if demo {
            demoSessions.removeAll { $0.id == id }
        } else {
            if hideHealthKitWorkout,
               let workoutID = realSessions.first(where: { $0.id == id })?.healthKitWorkout?.id {
                try await updateHiddenHealthKitWorkoutIDs { $0.insert(workoutID) }
            }
            do {
                try await store.deleteSession(id: id)
            } catch {
                if hideHealthKitWorkout,
                   let workoutID = realSessions.first(where: { $0.id == id })?.healthKitWorkout?.id {
                    try await updateHiddenHealthKitWorkoutIDs { $0.remove(workoutID) }
                }
                throw error
            }
            realSessions.removeAll { $0.id == id }
            await refreshStorageSummary()
        }
        await recomputeAnalytics(exportToHealth: false)
    }

    public func deleteAllRealSessions() async throws {
        if isSyncingHealth { await withCheckedContinuation { syncWaiters.append($0) } }
        let alreadyHidden = try await store.loadHiddenHealthKitWorkoutIDs()
        let diskSessions = try await store.loadAllSessions()
        let workoutIDs = Set(
            (realSessions + diskSessions)
                .filter { !$0.isDemo }
                .compactMap { $0.healthKitWorkout?.id }
        )
        if !workoutIDs.isEmpty {
            try await updateHiddenHealthKitWorkoutIDs { $0.formUnion(workoutIDs) }
        }
        do {
            try await store.deleteAllRealSessions()
        } catch {
            let remaining = try await store.loadAllSessions()
            let retained = Set(remaining.compactMap { $0.healthKitWorkout?.id })
                .intersection(workoutIDs).subtracting(alreadyHidden)
            try await updateHiddenHealthKitWorkoutIDs { $0.subtract(retained) }
            try await reloadRealData()
            await recomputeAnalytics(exportToHealth: false)
            throw error
        }
        realSessions = []
        await refreshStorageSummary()
        await recomputeAnalytics(exportToHealth: false)
        let hasHidden = !workoutIDs.isEmpty || hiddenHealthKitWorkoutCount > 0
        statusNotice = AppStatusNotice(
            tone: .info,
            message: "Deleted all locally stored sessions.",
            detail: hasHidden
                ? "Hidden Apple Health workouts stay removed until restored in Settings. Your Apple Health data was not modified."
                : "Your Apple Health data was not modified."
        )
    }

    public func restoreHiddenHealthKitWorkouts() async throws {
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            throw LocalStoreError.writeFailed("Apple Health is unavailable on this device.")
        }
        let previousHidden = try await store.loadHiddenHealthKitWorkoutIDs()
        guard !previousHidden.isEmpty else {
            hiddenHealthKitWorkoutCount = 0
            await refreshStorageSummary()
            return
        }

        guard !isRestoring else {
            throw LocalStoreError.writeFailed("A restore is already in progress.")
        }
        isRestoring = true
        defer {
            isRestoring = false
            restoredWorkoutIDs = nil
        }

        try await updateHiddenHealthKitWorkoutIDs { $0.subtract(previousHidden) }
        await refreshStorageSummary()

        if isSyncingHealth {
            pendingHealthSync = true
            pendingFullRefresh = true
            await withCheckedContinuation { syncWaiters.append($0) }
        } else {
            await syncHealthKit(forceFullRefresh: true)
        }

        let visibleIDs = Set(realSessions.compactMap { $0.healthKitWorkout?.id })
        let missing = previousHidden.subtracting((restoredWorkoutIDs ?? []).intersection(visibleIDs))
        if !missing.isEmpty {
            try await updateHiddenHealthKitWorkoutIDs { $0.formUnion(missing) }
            try await reloadRealData()
            await recomputeAnalytics(exportToHealth: false)
            await refreshStorageSummary()
            if restoredWorkoutIDs != nil {
                throw LocalStoreError.writeFailed("Apple Health did not return \(missing.count) hidden workout(s). Check read access and try again.")
            }
            throw LocalStoreError.writeFailed(statusNotice?.detail ?? "Could not restore hidden Apple Health workouts.")
        }
    }

    private func updateHiddenHealthKitWorkoutIDs(
        _ transform: @escaping @Sendable (inout Set<UUID>) -> Void
    ) async throws {
        let previous = hiddenIDMutationTail
        let store = self.store
        let task = Task<Int, Error> {
            await previous?.value
            var ids = try await store.loadHiddenHealthKitWorkoutIDs()
            transform(&ids)
            try await store.saveHiddenHealthKitWorkoutIDs(ids)
            return ids.count
        }
        hiddenIDMutationTail = Task { _ = try? await task.value }
        hiddenHealthKitWorkoutCount = try await task.value
    }

    public func exportSessionCSVFile(sessionID: UUID) throws -> URL {
        guard let session = session(byID: sessionID) else {
            throw LocalStoreError.writeFailed("Session not found for export.")
        }
        let csv = csvExporter.exportSessionCSV(session, analysis: analysisBySessionID[sessionID])
        let dateStamp = Self.exportDateStamp(session.startDate)
        let prefix = session.isDemo ? "runlab-demo" : "runlab-run"
        return try csvExporter.exportToTemporaryFile(csv: csv, filename: "\(prefix)-\(dateStamp).csv")
    }

    public func exportAllSessionsCSVFile() throws -> URL {
        let sessions = activeSessions
        let csv = csvExporter.exportLongitudinalSummaryCSV(sessions: sessions, analyses: analysisBySessionID)
        let dateStamp = Self.exportDateStamp(nowProvider())
        let prefix = isDemoMode ? "runlab-demo-summary" : "runlab-summary"
        return try csvExporter.exportToTemporaryFile(csv: csv, filename: "\(prefix)-\(dateStamp).csv")
    }

    public func cleanupExportFile(at url: URL) {
        csvExporter.cleanupTemporaryExport(at: url)
    }

    // MARK: - Private helpers

    private func upsertSession(_ session: MatchedRunSession) async throws {
        func insertOrReplace(in sessions: inout [MatchedRunSession]) {
            sessions.removeAll { $0.id == session.id }
            let index = sessions.firstIndex { MatchedRunSession.newestFirst(session, $0) } ?? sessions.endIndex
            sessions.insert(session, at: index)
        }
        if session.isDemo {
            insertOrReplace(in: &demoSessions)
        } else {
            try await store.saveSession(session)
            insertOrReplace(in: &realSessions)
            await refreshStorageSummary()
        }
        await recomputeAnalytics()
    }

    private func populateDemoCohortIfNeeded() {
        if demoSessions.isEmpty { populateDemoCohort() }
    }

    private func populateDemoCohort() {
        let cohort = demoGenerator.generateCohort(referenceDate: nowProvider())
        demoSessions = cohort.sessions.sorted(by: MatchedRunSession.newestFirst)
        demoOutdoorVO2Samples = cohort.outdoorVO2Samples.sorted(by: OutdoorVO2MaxSample.newestFirst)
        demoProfile = cohort.demoProfile
    }

    private func refreshStorageSummary() async {
        if let localStore = store as? LocalSessionStore {
            storageSummary = await localStore.storageSummary()
        }
    }

    private struct AnalyticsKey: Equatable {
        let profile: UserPhysiologyProfile
        let units: UnitPreference
        let day: Date
    }

    private struct CohortAnalytics: Sendable {
        let analyses: [UUID: WorkoutAnalysisSnapshot]
        let effectiveVO2: [UUID: MetricAvailability<VO2MaxEstimate>]
        let matchableIDs: Set<UUID>
        let vo2: MetricAvailability<VO2MaxEstimate>
        let predictions: MetricAvailability<RacePredictionSet>
        let agreement: MetricAvailability<DeviceAgreementSummary>
        let stats: [RunScope: RunningStatsSummary]

        init(sessions: [MatchedRunSession], profile: UserPhysiologyProfile, units: UnitPreference, now: Date) {
            var snapshots: [UUID: WorkoutAnalysisSnapshot] = [:]
            var estimates: [UUID: MetricAvailability<VO2MaxEstimate>] = [:]
            for session in sessions {
                let snapshot = WorkoutAnalyzer.analyze(session: session, profile: profile, includeTrace: session.isIndoorRun)
                snapshots[session.id] = snapshot
                estimates[session.id] = snapshot.vo2Max.isAvailable
                    ? snapshot.vo2Max : VO2MaxEstimator.estimateSingleRun(session: session, profile: profile)
            }
            analyses = snapshots
            effectiveVO2 = estimates
            matchableIDs = SessionMatcher.matchableSessionIDs(in: sessions)
            let pooled = VO2MaxEstimator.estimateLongitudinal(sessions: sessions, profile: profile, referenceDate: now)
            let recent = sessions.filter { $0.isIndoorRun && (0...56 * 86400).contains(now.timeIntervalSince($0.startDate)) }
            vo2 = pooled.isAvailable ? pooled : recent.compactMap { snapshots[$0.id]?.vo2Max }.first(where: \.isAvailable) ?? pooled
            predictions = RaceTimePredictor.predict(sessions: sessions, profile: profile, referenceDate: now)
            agreement = DeviceAgreementAnalyzer.summarize(sessions: sessions.filter(\.isIndoorRun))
            stats = Dictionary(uniqueKeysWithValues: RunScope.allCases.map { scope in
                (scope, RecordsAndStatsEngine.summarize(sessions: sessions.filter(scope.includes), units: units, referenceDate: now))
            })
        }
    }

    private struct AnalyticsJob {
        let id = UUID()
        let key: AnalyticsKey
        let task: Task<CohortAnalytics, Never>
    }

    @ObservationIgnored private var publishedAnalyticsJobID: UUID?
    @ObservationIgnored private var analyticsJobs: [Bool: AnalyticsJob] = [:]

    private func recomputeAnalytics(exportToHealth: Bool = true) async {
        let demo = isDemoMode
        let now = nowProvider()
        let key = AnalyticsKey(profile: activeProfile, units: preferences.units, day: Calendar.current.startOfDay(for: now))
        if analyticsJobs[demo]?.key != key {
            let sessions = activeSessions
            analyticsJobs[demo] = AnalyticsJob(key: key, task: Task.detached(priority: .userInitiated) {
                CohortAnalytics(sessions: sessions, profile: key.profile, units: key.units, now: now)
            })
        }
        guard let job = analyticsJobs[demo] else { return }
        let result = await job.task.value
        guard demo == isDemoMode, analyticsJobs[demo]?.id == job.id,
              key.profile == activeProfile, key.units == preferences.units else { return }
        publishedAnalyticsJobID = job.id
        analysisBySessionID = result.analyses
        effectiveVO2BySessionID = result.effectiveVO2
        matchableSessionIDs = result.matchableIDs
        longitudinalVO2Max = result.vo2
        racePredictions = result.predictions
        deviceAgreementSummary = result.agreement
        statsByScope = result.stats
        if exportToHealth { await exportIndoorVO2ToHealthIfEnabled() }
    }

    private func exportIndoorVO2ToHealthIfEnabled() async {
        guard !isRestoring else { return }
        guard !isDemoMode else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .demoMode
            return
        }
        guard preferences.syncIndoorVO2ToHealth else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .disabled
            return
        }
        guard healthService.isHealthDataAvailable else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .healthDataUnavailable
            return
        }
        guard let job = analyticsJobs[false], job.id == publishedAnalyticsJobID,
              job.key.profile == preferences.profile else { return }
        let samples: [IndoorVO2HealthSample] = realSessions.compactMap { session in
            guard !session.isDemo, session.isIndoorRun else { return nil }
            guard let estimate = effectiveVO2BySessionID[session.id]?.value,
                  estimate.vo2MaxMLKgMin.isFinite, (20...90).contains(estimate.vo2MaxMLKgMin) else {
                return nil
            }
            return IndoorVO2HealthSample(
                sessionID: session.healthKitWorkout?.id ?? session.id,
                localSessionID: session.id,
                startDate: session.healthKitWorkout?.startDate ?? session.startDate,
                endDate: session.healthKitWorkout?.endDate ?? session.endDate,
                vo2MaxMLKgMin: estimate.vo2MaxMLKgMin
            )
        }
        guard !samples.isEmpty else {
            vo2ExportGeneration += 1
            indoorVO2ExportStatus = .noEligibleSamples
            return
        }

        vo2ExportGeneration += 1
        let generation = vo2ExportGeneration
        activeVO2ExportCount += 1
        isExportingIndoorVO2 = true
        indoorVO2ExportStatus = .exporting
        let result = await healthService.saveIndoorVO2MaxSamples(samples)
        activeVO2ExportCount = max(0, activeVO2ExportCount - 1)
        isExportingIndoorVO2 = activeVO2ExportCount > 0
        guard generation == vo2ExportGeneration else { return }

        switch result {
        case .saved(let count, let skippedCount, let savedAt):
            lastIndoorVO2ExportAt = savedAt
            indoorVO2ExportStatus = .saved(count: count, skippedCount: skippedCount, at: savedAt)
        case .upToDate(let skippedCount, let checkedAt):
            indoorVO2ExportStatus = .upToDate(skippedCount: skippedCount, at: checkedAt)
        case .noEligibleSamples:
            indoorVO2ExportStatus = .noEligibleSamples
        case .healthDataUnavailable:
            indoorVO2ExportStatus = .healthDataUnavailable
        case .writePermissionNotDetermined:
            indoorVO2ExportStatus = .writePermissionNotDetermined
        case .writePermissionDenied:
            indoorVO2ExportStatus = .writePermissionDenied
        case .versionLimitReached:
            indoorVO2ExportStatus = .versionLimitReached
        case .notSupported:
            indoorVO2ExportStatus = .notSupported
        case .failed(let message, let at):
            indoorVO2ExportStatus = .failed(message: message, at: at)
        }
    }

    private static func exportDateStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }
}
