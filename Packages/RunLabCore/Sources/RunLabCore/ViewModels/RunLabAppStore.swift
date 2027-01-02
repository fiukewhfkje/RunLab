import Foundation
import Observation
import OSLog

private let syncLogger = Logger(subsystem: "com.ashtonchang.RunLab", category: "Sync")

public enum ManualSaveError: Error {
    case healthLinkNotSaved
}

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
    public let retryHealthSync: Bool

    public init(id: UUID = UUID(), tone: AppNoticeTone, message: String, detail: String? = nil, retryHealthSync: Bool = false) {
        self.id = id
        self.tone = tone
        self.message = message
        self.detail = detail
        self.retryHealthSync = retryHealthSync
    }
}

@Observable
@MainActor
public final class RunLabAppStore {
    public static let currentHealthHistoryBackfillVersion = 3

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
    private var matchableSessionIDs: Set<UUID> = []
    public private(set) var longitudinalVO2Max: MetricAvailability<VO2MaxEstimate> = .unavailable(
        reason: "No workouts loaded yet.",
        guidance: nil,
        methodVersion: MethodVersion.vo2SubmaxLinear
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
    private var checkedEmptyHistory = false
    private var needsEmptyHistoryCheck: Bool {
        realSessions.isEmpty && hiddenHealthKitWorkoutCount == 0 && !preferences.retiredHealthAccessHint && !isDemoMode
    }

    public var showHealthAccessHint: Bool {
        needsEmptyHistoryCheck && checkedEmptyHistory && !isSyncingHealth && statusNotice == nil
    }

    public func dismissHealthAccessHint() async {
        _ = await savePreferences { $0.retiredHealthAccessHint = true }
    }

    public private(set) var lastHealthSyncAt: Date?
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
        activeSessions.filter { $0.canMatchAsTreadmill }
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
        if let cached = analysisBySessionID[sessionID] { return cached.vo2Max }
        guard let session = session(byID: sessionID) else {
            return .unavailable(reason: "Session unavailable.", guidance: nil, methodVersion: MethodVersion.vo2SubmaxLinear)
        }
        return VO2MaxEstimator.displayEstimate(data: RunData(session), profile: activeProfile)
    }

    public func hasMatchCandidates(for sessionID: UUID) -> Bool {
        matchableSessionIDs.contains(sessionID)
    }

    @ObservationIgnored private var realDataRevision = 0

    private func reloadRealData() async throws {
        for attempt in 0..<5 {
            let startRevision = realDataRevision
            let outdoorSamples = try await store.loadOutdoorVO2Samples()
            let sessions = try await store.loadAllSessions()
            let hiddenIDs = try await store.loadHiddenHealthKitWorkoutIDs()
            if realDataRevision != startRevision && attempt < 4 {
                continue
            }
            realSessions = sessions.filter { session in
                guard !session.isDemo else { return false }
                guard let workout = session.healthKitWorkout else { return true }
                return !hiddenIDs.contains(workout.id)
            }.sorted(by: MatchedRunSession.newestFirst)
            realOutdoorVO2Samples = outdoorSamples.sorted(by: OutdoorVO2MaxSample.newestFirst)
            hiddenHealthKitWorkoutCount = hiddenIDs.count
            return
        }
    }

    public func bootstrap() async {
        csvExporter.sweepOrphanedTemporaryExports()
        do {
            preferences = try await store.loadPreferences()
            loadedPreferences = true
            try await reloadRealData()
            if !realSessions.isEmpty || hiddenHealthKitWorkoutCount > 0 {
                await dismissHealthAccessHint()
            }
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

    public private(set) var healthReadDeferred = false

    public func deferHealthRead() {
        healthReadDeferred = true
    }

    @ObservationIgnored private var isRequestingHealthAuth = false

    public func requestHealthAccessAndSync() async {
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            statusNotice = AppStatusNotice(
                tone: .warning,
                message: "Apple Health is unavailable on this device.",
                detail: "You can still log manual run totals."
            )
            return
        }
        guard !isRequestingHealthAuth else { return }
        isRequestingHealthAuth = true
        defer { isRequestingHealthAuth = false }

        do {
            statusNotice = AppStatusNotice(tone: .syncing, message: "Requesting Apple Health access…")
            healthAuthState = try await healthService.requestReadAuthorization()
            if healthAuthState == .notAvailableOnDevice {
                statusNotice = AppStatusNotice(
                    tone: .warning,
                    message: "Apple Health is unavailable on this device.",
                    detail: "You can still log manual run totals."
                )
                return
            }
            guard healthAuthState == .requested else {
                healthAuthState = .failed
                statusNotice = AppStatusNotice(
                    tone: .info,
                    message: "Couldn’t connect Apple Health.",
                    detail: "You can try again anytime in Settings."
                )
                return
            }
            healthReadDeferred = false
            await syncHealthKit(forceFullRefresh: true)
        } catch {
            let ns = error as NSError
            syncLogger.error("Health authorization failed domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
            healthAuthState = .failed
            statusNotice = AppStatusNotice(
                tone: .info,
                message: "Couldn’t connect Apple Health.",
                detail: "You can try again anytime in Settings."
            )
        }
    }

    @ObservationIgnored private var syncWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var pendingHealthSync = false
    @ObservationIgnored private var pendingFullRefresh = false
    @ObservationIgnored private var restoredWorkoutIDs: Set<UUID>?
    public private(set) var isRestoring = false
    public private(set) var isDeletingAll = false
    @ObservationIgnored private var deletionWaiters: [CheckedContinuation<Void, Never>] = []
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
            return
        }
        await syncHealthKit(forceFullRefresh: false)
    }

    public func processWorkoutDelivery() async {
        await syncHealthKit()
        if isSyncingHealth {
            await withCheckedContinuation { syncWaiters.append($0) }
        }
    }

    public func syncHealthKit(forceFullRefresh: Bool = false) async {
        guard !healthReadDeferred else { return }
        while isDeletingAll { await withCheckedContinuation { deletionWaiters.append($0) } }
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
            if fullRefresh && isRestoring && succeeded {
                restoredWorkoutIDs = (restoredWorkoutIDs ?? []).union(reconciliationNotices.compactMap { notice -> UUID? in
                    guard notice.kind == .workoutAdded || notice.kind == .workoutUpdated else { return nil }
                    return notice.workoutID
                })
            }
            fullRefresh = pendingFullRefresh
        } while pendingHealthSync
    }

    private func runHealthSync(forceFullRefresh: Bool) async -> Bool {
        if statusNotice?.retryHealthSync == true { statusNotice = nil }
        let needsFullCheck = needsEmptyHistoryCheck && !checkedEmptyHistory
        checkedEmptyHistory = false
        var step = "import"
        let effectiveFullRefresh = forceFullRefresh || needsHealthHistoryBackfill || needsFullCheck
        do {
            let summary = try await HealthSyncCoordinator.performSync(
                healthService: healthService,
                store: store,
                forceFullRefresh: effectiveFullRefresh,
                persistDetectedProfile: false,
                now: nowProvider()
            )
            step = "reload"
            try await reloadRealData()
            step = "link"
            try await linkIndoorWalks()
            lastHealthSyncAt = summary.syncedAt
            reconciliationNotices = summary.reconciliation.notices
            markHealthAuthorizationAlreadyRequested()

            let saved = await savePreferences { updated in
                if !self.realSessions.isEmpty || self.hiddenHealthKitWorkoutCount > 0 { updated.retiredHealthAccessHint = true }
                updated.profile.fillMissingMeasurements(age: summary.detectedAgeYears,
                                                        restingHR: summary.detectedRestingHeartRateBPM)
                if effectiveFullRefresh && updated.healthHistoryBackfillVersion < Self.currentHealthHistoryBackfillVersion {
                    updated.healthHistoryBackfillVersion = Self.currentHealthHistoryBackfillVersion
                }
            }

            await refreshStorageSummary()
            await recomputeAnalytics()

            guard saved else { return false }
            checkedEmptyHistory = !summary.sampleRefreshFailed && !needsHealthHistoryBackfill && needsEmptyHistoryCheck
            let unlinked = summary.reconciliation.unlinkedSessionIDs.count

            if summary.sampleRefreshFailed {
                if !pendingHealthSync {
                    statusNotice = AppStatusNotice(
                        tone: .info,
                        message: "Some workout details didn’t update yet.",
                        detail: "Saved readings are kept. RunLab will try again next time you open the app.",
                        retryHealthSync: true
                    )
                }
            } else if unlinked > 0 {
                statusNotice = AppStatusNotice(
                    tone: .warning,
                    message: "Apple Health workout deleted; local treadmill data preserved.",
                    detail: "\(unlinked) matched session(s) kept their local treadmill record."
                )
            } else {
                statusNotice = nil
            }
            return true
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { return false }
            let ns = ((error as? TemporaryHealthReadError)?.underlying ?? error) as NSError
            syncLogger.error("Sync step=\(step, privacy: .public) domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
            if !pendingHealthSync {
                statusNotice = AppStatusNotice(
                    tone: .info,
                    message: "Couldn’t update from Apple Health.",
                    detail: "Your saved workouts are still here.",
                    retryHealthSync: true
                )
            }
            return false
        }
    }

    private var loadedPreferences = false
    @ObservationIgnored private var preferenceSaveTail: Task<Bool, Never>?

    private func savePreferences(_ change: @escaping @MainActor (inout AppPreferences) -> Void) async -> Bool {
        let previous = preferenceSaveTail
        let task = Task { @MainActor in
            _ = await previous?.value
            do {
                if !loadedPreferences {
                    preferences = try await store.loadPreferences()
                    loadedPreferences = true
                }
                var updated = preferences
                change(&updated)
                guard updated != preferences else { return true }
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

    public func updateProfile(_ profile: UserPhysiologyProfile) async {
        _ = await editProfile { $0 = profile }
    }

    public func editProfile(_ edit: @escaping @MainActor (inout UserPhysiologyProfile) -> Void) async -> Bool {
        guard await savePreferences({ edit(&$0.profile) }) else { return false }
        await recomputeAnalytics()
        return true
    }

    public var observedMaxHeartRateSuggestion: ObservedMaxHeartRateSuggestion? {
        ObservedMaxHeartRateDetector.suggest(
            sessions: realSessions,
            profile: preferences.profile,
            dismissedBPM: preferences.dismissedObservedMaxHRBPM
        )
    }

    public func acceptObservedMaxHeartRate(_ bpm: Int) async -> Bool {
        guard (130...230).contains(bpm) else { return false }
        return await editProfile { $0.customMaxHeartRateBPM = Double(bpm) }
    }

    public func dismissObservedMaxHeartRate(_ bpm: Int) async {
        _ = await savePreferences {
            $0.dismissedObservedMaxHRBPM = max($0.dismissedObservedMaxHRBPM ?? 0, bpm)
        }
    }

    public func dismissStatusNotice() {
        statusNotice = nil
    }

    @ObservationIgnored private var pendingManualWrites: Set<UUID> = []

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
        guard startDate.timeIntervalSinceReferenceDate.isFinite,
              durationSeconds.isFinite,
              entry.totalDistanceMeters.isFinite else {
            throw LocalStoreError.writeFailed("Enter valid numeric values.")
        }
        guard entry.totalDistanceMeters > 0 else {
            throw LocalStoreError.writeFailed("Enter a positive distance.")
        }
        if let incline = entry.averageInclinePercent {
            guard incline.isFinite, (-15...30).contains(incline) else {
                throw LocalStoreError.writeFailed("Incline must be between -15% and 30%.")
            }
        }
        if let speed = entry.constantSpeedMetersPerSecond {
            guard speed.isFinite, speed > 0 else {
                throw LocalStoreError.writeFailed("Enter a positive speed.")
            }
        }
        guard durationSeconds > 0 else {
            throw LocalStoreError.writeFailed("Enter a valid duration.")
        }
        guard activity.supportsTreadmill else { throw LocalStoreError.writeFailed("Choose Run or Walk.") }
        let trimmedInputLabel = entry.machineLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferredLabel = preferences.profile.preferredTreadmillLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let machineLabel: String
        if entry.isOutdoor {
            machineLabel = "Outdoor"
        } else if let trimmedInputLabel, !trimmedInputLabel.isEmpty {
            machineLabel = trimmedInputLabel
        } else if let preferredLabel, !preferredLabel.isEmpty {
            machineLabel = preferredLabel
        } else {
            machineLabel = "Manual \(activity.name)"
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var treadmillRecord = TreadmillSessionRecord(
            startDate: startDate,
            endDate: startDate.addingTimeInterval(durationSeconds),
            captureMode: .manualConsole,
            machineLabel: machineLabel,
            manualEntry: entry,
            totalDistanceMeters: entry.totalDistanceMeters,
            totalDistanceProvenance: .manualInput
        )

        treadmillRecord.activity = activity
        var updated: MatchedRunSession
        if let sessionID {
            guard var existing = session(byID: sessionID), (existing.isIndoorFootWorkout || existing.isManualOnly) else {
                throw LocalStoreError.writeFailed("Session no longer exists.")
            }
            if let treadmill = existing.treadmillSession, treadmill.manualEntry == nil {
                throw LocalStoreError.writeFailed("Manual totals cannot replace recorded telemetry.")
            }
            if existing.isManualOnly {
                guard durationSeconds >= 60 else {
                    throw LocalStoreError.writeFailed("Enter at least a minute.")
                }
                guard durationSeconds <= 604800 else {
                    throw LocalStoreError.writeFailed("Enter up to 7 days.")
                }
            }
            if let previous = existing.treadmillSession {
                treadmillRecord.id = previous.id
                if existing.isManualOnly {
                    treadmillRecord.endDate = previous.endDate
                    treadmillRecord.startDate = previous.endDate.addingTimeInterval(-durationSeconds)
                }
            }
            if let watch = existing.healthKitWorkout {
                treadmillRecord.startDate = watch.startDate
                treadmillRecord.endDate = watch.endDate
            }
            treadmillRecord.activity = existing.activity
            existing.treadmillSession = treadmillRecord
            existing.title = trimmedTitle.isEmpty ? existing.activityTitle : trimmedTitle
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
            guard durationSeconds >= 60 else {
                throw LocalStoreError.writeFailed("Enter at least a minute.")
            }
            guard durationSeconds <= 604800 else {
                throw LocalStoreError.writeFailed("Enter up to 7 days.")
            }
            guard treadmillRecord.endDate.timeIntervalSinceReferenceDate.isFinite else {
                throw LocalStoreError.writeFailed("Enter valid numeric values.")
            }
            updated = MatchedRunSession(
                title: trimmedTitle.isEmpty ? "\(entry.isOutdoor ? "Outdoor" : "Indoor") \(activity.name)" : trimmedTitle,
                notes: notes?.isEmpty == true ? nil : notes,
                treadmillSession: treadmillRecord,
                isDemo: isDemoMode,
                createdAt: now,
                updatedAt: now
            )
        }

        guard !isDeletingAll, pendingManualWrites.insert(updated.id).inserted else {
            throw LocalStoreError.writeFailed("This workout is still saving.")
        }
        defer { pendingManualWrites.remove(updated.id) }
        try await upsertSession(updated)
        guard sessionID == nil, updated.isManualOnly, !updated.isDemo else { return updated }
        let exportedID: UUID
        do {
            exportedID = try await healthService.saveManualWorkout(updated)
        } catch {
            statusNotice = AppStatusNotice(tone: .error, message: "Saved in RunLab only.", detail: error.localizedDescription)
            return updated
        }
        return try await linkExportedManualWorkout(updated, exportedID: exportedID)
    }

    public func retryManualWorkoutHealthExport(sessionID: UUID) async throws -> MatchedRunSession {
        guard !isDeletingAll, pendingManualWrites.insert(sessionID).inserted else {
            throw LocalStoreError.writeFailed("This workout is still saving.")
        }
        defer { pendingManualWrites.remove(sessionID) }
        guard let existing = realSessions.first(where: { $0.id == sessionID }),
              !existing.isDemo,
              existing.isManualOnly else {
            throw LocalStoreError.writeFailed("Manual workout no longer exists.")
        }
        if existing.exportedWorkoutID != nil {
            return existing
        }
        guard existing.activity.supportsTreadmill,
              let record = existing.treadmillSession,
              let entry = record.manualEntry,
              record.startDate.timeIntervalSinceReferenceDate.isFinite,
              record.endDate.timeIntervalSinceReferenceDate.isFinite,
              record.endDate > record.startDate,
              record.endDate.timeIntervalSince(record.startDate).isFinite,
              record.endDate.timeIntervalSince(record.startDate) <= 604800,
              entry.totalDistanceMeters.isFinite,
              entry.totalDistanceMeters > 0 else {
            throw ManualHealthWriteError.invalidWorkout
        }
        let exportedID = try await healthService.saveManualWorkout(existing)
        return try await linkExportedManualWorkout(existing, exportedID: exportedID)
    }

    private func linkExportedManualWorkout(_ session: MatchedRunSession, exportedID: UUID) async throws -> MatchedRunSession {
        var linked = session
        linked.exportedWorkoutID = exportedID
        linked.updatedAt = nowProvider()
        do {
            try await store.saveSession(linked)
        } catch {
            throw ManualSaveError.healthLinkNotSaved
        }
        Self.insertOrReplace(linked, in: &realSessions)
        realDataRevision += 1
        if statusNotice?.message == "Saved in RunLab only." {
            statusNotice = nil
        }
        await recomputeAnalytics()
        return linked
    }

    @ObservationIgnored private var pendingRecordings: Set<UUID> = []

    public func saveRecordedTreadmillSession(
        _ record: TreadmillSessionRecord,
        title: String = "Treadmill Session",
        notes: String? = nil
    ) async throws -> MatchedRunSession {
        guard !isDeletingAll else { throw LocalStoreError.writeFailed("Workouts are being deleted.") }
        guard pendingRecordings.insert(record.id).inserted else {
            throw LocalStoreError.writeFailed("This workout is still saving.")
        }
        defer { pendingRecordings.remove(record.id) }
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
        let pool = session.isDemo ? demoSessions : realSessions
        return pool.first { $0.treadmillSession?.id == record.id } ?? session
    }

    private func linkIndoorWalks() async throws {
        guard !isDemoMode else { return }
        let linked = Set(realSessions.filter(\.isMatched).compactMap { $0.treadmillSession?.id })
        let unmatchedRealTreadmills = realSessions.filter(\.canMatchAsTreadmill)
        for session in unmatchedRealTreadmills {
            if let id = session.treadmillSession?.id, linked.contains(id) {
                guard !isDeletingAll, pendingManualWrites.insert(session.id).inserted else { continue }
                defer { pendingManualWrites.remove(session.id) }
                try await deleteSession(id: session.id, demo: false, hideHealthKitWorkout: false)
            }
        }
        let belts = realSessions.filter { $0.canMatchAsTreadmill && $0.treadmillSession?.captureMode == .ftmsLive }
        guard !belts.isEmpty else { return }
        let watches = realSessions.filter { $0.isIndoorFootWorkout && $0.healthKitWorkout != nil && $0.treadmillSession == nil }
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
                                       clockOffsetSeconds: 0, userConfirmed: false, realOnly: true)
        }
    }

    public func matchCandidates(for session: MatchedRunSession) -> [SessionMatchCandidate] {
        if let workout = session.healthKitWorkout, session.treadmillSession == nil {
            let candidates = unmatchedTreadmillSessions.compactMap(\.treadmillSession)
            return SessionMatcher.findMatchCandidates(workout: workout, treadmillSessions: candidates)
        }
        if session.canMatchAsTreadmill, let treadmill = session.treadmillSession {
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
                              clockOffsetSeconds: TimeInterval, userConfirmed: Bool,
                              realOnly: Bool = false) async throws -> MatchedRunSession {
        let merging = Set([workoutSessionID, treadmillSessionID])
        let pool = realOnly ? realSessions : activeSessions
        guard !isDeletingAll, pendingManualWrites.isDisjoint(with: merging),
              let workoutSession = pool.first(where: { $0.id == workoutSessionID }),
              workoutSession.isIndoorFootWorkout, workoutSession.treadmillSession == nil,
              let workout = workoutSession.healthKitWorkout,
              let treadmillSessionWrapper = pool.first(where: { $0.id == treadmillSessionID }),
              treadmillSessionWrapper.canMatchAsTreadmill,
              workoutSession.isDemo == treadmillSessionWrapper.isDemo,
              let treadmill = treadmillSessionWrapper.treadmillSession
        else {
            throw LocalStoreError.writeFailed("Matching sessions could not be found.")
        }

        pendingManualWrites.formUnion(merging)
        defer { pendingManualWrites.subtract(merging) }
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
        guard !isDeletingAll, pendingManualWrites.insert(sessionID).inserted else {
            throw LocalStoreError.writeFailed("This workout is still saving.")
        }
        defer { pendingManualWrites.remove(sessionID) }
        hk.indoorClassification = isIndoor ? .confirmedIndoor : .confirmedOutdoor
        existing.healthKitWorkout = hk
        if existing.title.contains("Needs Indoor Review") { existing.title = existing.activityTitle }
        existing.updatedAt = nowProvider()
        try await upsertSession(existing)
    }

    public func deleteSession(id: UUID, alsoDeleteFromHealth: Bool = false) async throws {
        let demo = isDemoMode
        guard !isDeletingAll, pendingManualWrites.insert(id).inserted else {
            throw LocalStoreError.writeFailed("This workout is still saving.")
        }
        defer { pendingManualWrites.remove(id) }
        if alsoDeleteFromHealth, !demo, let workout = session(byID: id),
           workout.isManualOnly, let exportedID = workout.exportedWorkoutID {
            try await healthService.deleteManualWorkout(id: exportedID)
        }
        try await deleteSession(id: id, demo: demo, hideHealthKitWorkout: true)
    }

    private func deleteSession(id: UUID, demo: Bool, hideHealthKitWorkout: Bool) async throws {
        if demo {
            demoSessions.removeAll { $0.id == id }
        } else {
            let workoutID = hideHealthKitWorkout ? realSessions.first(where: { $0.id == id })?.healthKitWorkout?.id : nil
            var didHide = false
            if let workoutID {
                didHide = try await updateHiddenHealthKitWorkoutIDs { $0.insert(workoutID).inserted }
            }
            do {
                try await store.deleteSession(id: id)
            } catch {
                if let workoutID, didHide {
                    try await updateHiddenHealthKitWorkoutIDs { $0.remove(workoutID) }
                    try? await reloadRealData()
                    await recomputeAnalytics()
                }
                throw error
            }
            realSessions.removeAll { $0.id == id }
            realDataRevision += 1
            await refreshStorageSummary()
        }
        await recomputeAnalytics()
    }

    public func deleteAllRealSessions() async throws {
        guard !isSyncingHealth, !isDeletingAll, !isRestoring,
              pendingManualWrites.isEmpty, pendingRecordings.isEmpty else {
            throw LocalStoreError.writeFailed("Wait for the current workout changes to finish.")
        }
        isDeletingAll = true
        defer {
            isDeletingAll = false
            for waiter in deletionWaiters { waiter.resume() }
            deletionWaiters.removeAll()
        }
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
            await recomputeAnalytics()
            throw error
        }
        realSessions = []
        realDataRevision += 1
        await refreshStorageSummary()
        await recomputeAnalytics()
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
        guard !healthReadDeferred else {
            throw LocalStoreError.writeFailed("Allow Apple Health access before restoring hidden workouts.")
        }
        let previousHidden = try await store.loadHiddenHealthKitWorkoutIDs()
        guard !previousHidden.isEmpty else {
            hiddenHealthKitWorkoutCount = 0
            await refreshStorageSummary()
            return
        }

        guard !isRestoring, !isDeletingAll else {
            throw LocalStoreError.writeFailed("Workout changes are already in progress.")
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
            await recomputeAnalytics()
            await refreshStorageSummary()
            if restoredWorkoutIDs != nil {
                throw LocalStoreError.writeFailed("Apple Health did not return \(missing.count) hidden workout(s). Check read access and try again.")
            }
            throw LocalStoreError.writeFailed(statusNotice?.detail ?? "Could not restore hidden Apple Health workouts.")
        }
    }

    @discardableResult
    private func updateHiddenHealthKitWorkoutIDs<Result: Sendable>(
        _ transform: @escaping @Sendable (inout Set<UUID>) -> Result
    ) async throws -> Result {
        let previous = hiddenIDMutationTail
        let store = self.store
        let task = Task<(Int, Result), Error> {
            await previous?.value
            var ids = try await store.loadHiddenHealthKitWorkoutIDs()
            let result = transform(&ids)
            try await store.saveHiddenHealthKitWorkoutIDs(ids)
            return (ids.count, result)
        }
        hiddenIDMutationTail = Task { _ = try? await task.value }
        let (count, result) = try await task.value
        hiddenHealthKitWorkoutCount = count
        realDataRevision += 1
        return result
    }

    public func exportSessionCSVFile(sessionID: UUID) throws -> URL {
        guard let session = session(byID: sessionID) else {
            throw LocalStoreError.writeFailed("Session not found for export.")
        }
        let csv = csvExporter.exportSessionCSV(session, analysis: analysisBySessionID[sessionID])
        let dateStamp = ExportPrivacySanitizer.exportTimestampSlug(session.startDate)
        let prefix = session.isDemo ? "runlab-demo" : "runlab-run"
        return try csvExporter.exportToTemporaryFile(csv: csv, filename: "\(prefix)-\(dateStamp).csv")
    }

    public func exportAllSessionsCSVFile() throws -> URL {
        let sessions = activeSessions
        let csv = csvExporter.exportLongitudinalSummaryCSV(sessions: sessions, analyses: analysisBySessionID)
        let dateStamp = ExportPrivacySanitizer.exportTimestampSlug(nowProvider())
        let prefix = isDemoMode ? "runlab-demo-summary" : "runlab-summary"
        return try csvExporter.exportToTemporaryFile(csv: csv, filename: "\(prefix)-\(dateStamp).csv")
    }

    public func cleanupExportFile(at url: URL) {
        csvExporter.cleanupTemporaryExport(at: url)
    }

    // MARK: - Private helpers

    private static func insertOrReplace(_ session: MatchedRunSession, in sessions: inout [MatchedRunSession]) {
        sessions.removeAll { $0.id == session.id }
        let index = sessions.firstIndex { MatchedRunSession.newestFirst(session, $0) } ?? sessions.endIndex
        sessions.insert(session, at: index)
    }

    private func upsertSession(_ session: MatchedRunSession) async throws {
        if session.isDemo {
            Self.insertOrReplace(session, in: &demoSessions)
        } else {
            try await store.saveSession(session)
            Self.insertOrReplace(session, in: &realSessions)
            realDataRevision += 1
            if !preferences.retiredHealthAccessHint { await dismissHealthAccessHint() }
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
        let matchableIDs: Set<UUID>
        let vo2: MetricAvailability<VO2MaxEstimate>
        let agreement: MetricAvailability<DeviceAgreementSummary>
        let stats: [RunScope: RunningStatsSummary]

        init(sessions: [MatchedRunSession], profile: UserPhysiologyProfile, units: UnitPreference, now: Date) {
            var snapshots: [UUID: WorkoutAnalysisSnapshot] = [:]
            for session in sessions {
                let snapshot = WorkoutAnalyzer.analyze(session: session, profile: profile, includeTrace: session.isIndoorRun)
                snapshots[session.id] = snapshot
            }
            analyses = snapshots
            matchableIDs = SessionMatcher.matchableSessionIDs(in: sessions)
            let pooled = VO2MaxEstimator.estimateLongitudinal(sessions: sessions, profile: profile, referenceDate: now)
            let recent = sessions.filter { $0.isIndoorRun && (0...56 * 86400).contains(now.timeIntervalSince($0.startDate)) }
            vo2 = pooled.isAvailable ? pooled : recent.compactMap { snapshots[$0.id]?.vo2Max }.first(where: \.isAvailable) ?? pooled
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

    @ObservationIgnored private var analyticsJobs: [Bool: AnalyticsJob] = [:]

    private func recomputeAnalytics() async {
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
        analysisBySessionID = result.analyses
        matchableSessionIDs = result.matchableIDs
        longitudinalVO2Max = result.vo2
        deviceAgreementSummary = result.agreement
        statsByScope = result.stats
    }
}
