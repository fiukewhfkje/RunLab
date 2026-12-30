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
    public private(set) var runningStats: RunningStatsSummary = RunningStatsSummary()

    public private(set) var healthAuthState: HealthAuthorizationState = .notRequested
    public private(set) var isSyncingHealth: Bool = false
    public private(set) var lastHealthSyncAt: Date?
    public private(set) var statusNotice: AppStatusNotice?
    public private(set) var reconciliationNotices: [HealthReconciliationNotice] = []
    public private(set) var storageSummary: LocalStorageSummary?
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

    public var latestSession: MatchedRunSession? {
        activeSessions.first
    }

    public var unmatchedHealthWorkouts: [MatchedRunSession] {
        activeSessions.filter { $0.healthKitWorkout != nil && $0.treadmillSession == nil }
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
        analysisBySessionID[sessionID]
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
        realSessions = try await store.loadAllSessions().filter { !$0.isDemo }.sorted { $0.startDate > $1.startDate }
        realOutdoorVO2Samples = outdoorSamples.sorted { $0.date > $1.date }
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

            if healthService.isHealthDataAvailable {
                await healthService.startObservingWorkouts { [weak self] in
                    Task { @MainActor [weak self] in
                        await self?.syncHealthKit(forceFullRefresh: false)
                    }
                }
            }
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

    @ObservationIgnored private var pendingHealthSync = false
    @ObservationIgnored private var pendingFullRefresh = false

    public func markHealthAuthorizationAlreadyRequested() {
        if healthAuthState == .notRequested { healthAuthState = .requested }
    }

    public func syncIfStale(minimumInterval: TimeInterval = 60) async {
        guard !isDemoMode, !isSyncingHealth, healthService.isHealthDataAvailable,
              healthAuthState == .requested else { return }
        if let lastHealthSyncAt, nowProvider().timeIntervalSince(lastHealthSyncAt) < minimumInterval {
            await exportIndoorVO2ToHealthIfEnabled()
        } else {
            await syncHealthKit(forceFullRefresh: false)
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
        defer { isSyncingHealth = false }
        var fullRefresh = forceFullRefresh
        repeat {
            pendingHealthSync = false
            pendingFullRefresh = false
            await runHealthSync(forceFullRefresh: fullRefresh)
            fullRefresh = pendingFullRefresh
        } while pendingHealthSync
    }

    private func runHealthSync(forceFullRefresh: Bool) async {
        do {
            let summary = try await HealthSyncCoordinator.performSync(
                healthService: healthService,
                store: store,
                forceFullRefresh: forceFullRefresh,
                now: nowProvider()
            )
            try await reloadRealData()
            lastHealthSyncAt = summary.syncedAt
            reconciliationNotices = summary.reconciliation.notices
            markHealthAuthorizationAlreadyRequested()

            let previousProfile = preferences.profile
            preferences.profile.fillMissingMeasurements(age: summary.detectedAgeYears,
                                                        restingHR: summary.detectedRestingHeartRateBPM)
            if preferences.profile != previousProfile {
                try? await store.savePreferences(preferences)
            }

            await refreshStorageSummary()
            await recomputeAnalytics()

            let added = summary.reconciliation.addedSessionIDs.count
            let updated = summary.reconciliation.updatedSessionIDs.count
            let unlinked = summary.reconciliation.unlinkedSessionIDs.count

            if unlinked > 0 {
                statusNotice = AppStatusNotice(
                    tone: .warning,
                    message: "Apple Health workout deleted; local treadmill data preserved.",
                    detail: "\(unlinked) matched session(s) kept their local treadmill record."
                )
            } else if realSessions.isEmpty && !isDemoMode {
                statusNotice = AppStatusNotice(
                    tone: .info,
                    message: "No indoor running workouts returned from Apple Health.",
                    detail: "Because Apple Health hides denied permissions as empty results, verify RunLab's read access in the Health app if you expected workouts."
                )
            } else if added > 0 || updated > 0 || summary.refreshedWorkoutCount > 0 {
                statusNotice = AppStatusNotice(
                    tone: .success,
                    message: "Apple Health sync complete.",
                    detail: "Added \(added), updated \(updated), refreshed \(summary.refreshedWorkoutCount) recent run(s)."
                )
            } else {
                statusNotice = nil
            }
        } catch {
            statusNotice = AppStatusNotice(
                tone: .error,
                message: "Apple Health sync failed.",
                detail: error.localizedDescription
            )
        }
    }

    public func toggleDemoMode(_ enabled: Bool) async {
        preferences.isDemoModeEnabled = enabled
        if enabled {
            populateDemoCohortIfNeeded()
        }
        try? await store.savePreferences(preferences)
        await recomputeAnalytics()
    }

    public func resetDemoData() {
        populateDemoCohort()
        Task { await recomputeAnalytics() }
    }

    public func updateUnits(_ units: UnitPreference) async {
        preferences.units = units
        try? await store.savePreferences(preferences)
        await recomputeAnalytics()
    }

    public func updateAppearance(_ appearance: AppearancePreference) async {
        preferences.appearance = appearance
        try? await store.savePreferences(preferences)
    }

    public func updateSyncIndoorVO2ToHealth(_ enabled: Bool) async {
        preferences.syncIndoorVO2ToHealth = enabled
        try? await store.savePreferences(preferences)
        if enabled {
            guard healthService.isHealthDataAvailable, !isDemoMode else { return }
            healthAuthState = (try? await healthService.requestReadAuthorization()) ?? .failed
            guard healthAuthState == .requested else { return }
            await exportIndoorVO2ToHealthIfEnabled()
        }
    }

    public func updateProfile(_ profile: UserPhysiologyProfile) async {
        preferences.profile = profile
        try? await store.savePreferences(preferences)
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
        notes: String? = nil
    ) async throws -> MatchedRunSession {
        let now = nowProvider()
        let clampedDuration = max(60, durationSeconds)
        let treadmillRecord = TreadmillSessionRecord(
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

        var updated: MatchedRunSession
        if let sessionID {
            guard var existing = session(byID: sessionID) else {
                throw LocalStoreError.writeFailed("Session no longer exists.")
            }
            if let treadmill = existing.treadmillSession, treadmill.manualEntry == nil {
                throw LocalStoreError.writeFailed("Manual totals cannot replace recorded telemetry.")
            }
            existing.treadmillSession = treadmillRecord
            existing.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? existing.title : title
            if let notes { existing.notes = notes }
            if let hk = existing.healthKitWorkout {
                let matched = SessionMatcher.confirmMatch(
                    workout: hk,
                    treadmill: treadmillRecord,
                    clockOffsetSeconds: 0,
                    confirmedAt: now
                )
                existing.matchMetadata = matched.matchMetadata
            }
            existing.updatedAt = now
            updated = existing
        } else {
            updated = MatchedRunSession(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Manual Treadmill Run" : title,
                notes: notes,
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
        try await upsertSession(session)
        return session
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
                    return lhs.overlapSeconds > rhs.overlapSeconds
                }
        }
        return []
    }

    public func confirmSessionMatch(
        workoutSessionID: UUID,
        treadmillSessionID: UUID,
        clockOffsetSeconds: TimeInterval = 0
    ) async throws -> MatchedRunSession {
        guard let workoutSession = session(byID: workoutSessionID),
              let workout = workoutSession.healthKitWorkout,
              let treadmillSessionWrapper = session(byID: treadmillSessionID),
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
        merged.id = workoutSession.id
        merged.title = workoutSession.title != "Indoor Run" ? workoutSession.title : treadmillSessionWrapper.title
        merged.notes = workoutSession.notes ?? treadmillSessionWrapper.notes
        merged.isDemo = workoutSession.isDemo
        merged.createdAt = min(workoutSession.createdAt, treadmillSessionWrapper.createdAt)
        merged.updatedAt = now

        try await upsertSession(merged)
        if treadmillSessionWrapper.id != merged.id {
            try await deleteSession(id: treadmillSessionWrapper.id, demo: merged.isDemo)
        }
        return merged
    }

    public func confirmAmbiguousIndoorWorkout(sessionID: UUID, isIndoor: Bool) async throws {
        guard var existing = session(byID: sessionID), var hk = existing.healthKitWorkout else { return }
        if isIndoor {
            hk.indoorClassification = .confirmedIndoor
            existing.healthKitWorkout = hk
            existing.updatedAt = nowProvider()
            try await upsertSession(existing)
        } else {
            try await deleteSession(id: sessionID)
        }
    }

    public func deleteSession(id: UUID) async throws {
        try await deleteSession(id: id, demo: isDemoMode)
    }

    private func deleteSession(id: UUID, demo: Bool) async throws {
        if demo {
            demoSessions.removeAll { $0.id == id }
        } else {
            try await store.deleteSession(id: id)
            realSessions.removeAll { $0.id == id }
            await refreshStorageSummary()
        }
        await recomputeAnalytics()
    }

    public func deleteAllRealSessions() async throws {
        try await store.deleteAllRealSessions()
        realSessions = []
        await refreshStorageSummary()
        await recomputeAnalytics()
        statusNotice = AppStatusNotice(
            tone: .info,
            message: "Deleted all locally stored sessions.",
            detail: "Your Apple Health data was not modified."
        )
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
            let index = sessions.firstIndex { $0.startDate <= session.startDate } ?? sessions.endIndex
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
        demoSessions = cohort.sessions.sorted { $0.startDate > $1.startDate }
        demoOutdoorVO2Samples = cohort.outdoorVO2Samples.sorted { $0.date > $1.date }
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
        let stats: RunningStatsSummary

        init(sessions: [MatchedRunSession], profile: UserPhysiologyProfile, units: UnitPreference, now: Date) {
            var snapshots: [UUID: WorkoutAnalysisSnapshot] = [:]
            var estimates: [UUID: MetricAvailability<VO2MaxEstimate>] = [:]
            for session in sessions {
                let snapshot = WorkoutAnalyzer.analyze(session: session, profile: profile)
                snapshots[session.id] = snapshot
                estimates[session.id] = snapshot.vo2Max.isAvailable
                    ? snapshot.vo2Max : VO2MaxEstimator.estimateSingleRun(session: session, profile: profile)
            }
            analyses = snapshots
            effectiveVO2 = estimates
            matchableIDs = SessionMatcher.matchableSessionIDs(in: sessions)
            let pooled = VO2MaxEstimator.estimateLongitudinal(sessions: sessions, profile: profile, referenceDate: now)
            let recent = sessions.filter { (0...56 * 86400).contains(now.timeIntervalSince($0.startDate)) }
            vo2 = pooled.isAvailable ? pooled : recent.compactMap { snapshots[$0.id]?.vo2Max }.first(where: \.isAvailable) ?? pooled
            predictions = RaceTimePredictor.predict(sessions: sessions, profile: profile, referenceDate: now)
            agreement = DeviceAgreementAnalyzer.summarize(sessions: sessions)
            stats = RecordsAndStatsEngine.summarize(sessions: sessions, units: units, referenceDate: now)
        }
    }

    private struct AnalyticsJob {
        let id = UUID()
        let key: AnalyticsKey
        let task: Task<CohortAnalytics, Never>
    }

    @ObservationIgnored private var publishedAnalyticsJobID: UUID?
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
        publishedAnalyticsJobID = job.id
        analysisBySessionID = result.analyses
        effectiveVO2BySessionID = result.effectiveVO2
        matchableSessionIDs = result.matchableIDs
        longitudinalVO2Max = result.vo2
        racePredictions = result.predictions
        deviceAgreementSummary = result.agreement
        runningStats = result.stats
        await exportIndoorVO2ToHealthIfEnabled()
    }

    private func exportIndoorVO2ToHealthIfEnabled() async {
        guard !isDemoMode, preferences.syncIndoorVO2ToHealth, healthService.isHealthDataAvailable,
              let job = analyticsJobs[false], job.id == publishedAnalyticsJobID,
              job.key.profile == preferences.profile else { return }
        let samples: [IndoorVO2HealthSample] = realSessions.compactMap { session in
            guard !session.isDemo, session.healthKitWorkout?.indoorClassification != .ambiguousNeedsReview else { return nil }
            guard let estimate = effectiveVO2BySessionID[session.id]?.value,
                  estimate.vo2MaxMLKgMin.isFinite, (20...90).contains(estimate.vo2MaxMLKgMin) else {
                return nil
            }
            return IndoorVO2HealthSample(
                sessionID: session.healthKitWorkout?.id ?? session.id,
                localSessionID: session.id,
                startDate: session.startDate,
                endDate: session.endDate,
                vo2MaxMLKgMin: estimate.vo2MaxMLKgMin
            )
        }
        guard !samples.isEmpty else { return }
        await healthService.saveIndoorVO2MaxSamples(samples)
    }

    private static func exportDateStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }
}
