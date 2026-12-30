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
    public private(set) var realSessions: [MatchedRunSession] = []
    public private(set) var demoSessions: [MatchedRunSession] = []
    public private(set) var realOutdoorVO2Samples: [OutdoorVO2MaxSample] = []
    public private(set) var demoOutdoorVO2Samples: [OutdoorVO2MaxSample] = []
    public private(set) var demoProfile: UserPhysiologyProfile = UserPhysiologyProfile(ageYears: 17, restingHeartRateBPM: 54)

    public private(set) var analysisBySessionID: [UUID: WorkoutAnalysisSnapshot] = [:]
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
        (isDemoMode ? demoSessions : realSessions)
            .sorted { $0.startDate > $1.startDate }
    }

    public var activeOutdoorVO2Samples: [OutdoorVO2MaxSample] {
        (isDemoMode ? demoOutdoorVO2Samples : realOutdoorVO2Samples)
            .sorted { $0.date > $1.date }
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

    public func bootstrap() async {
        do {
            preferences = try await store.loadPreferences()
            realSessions = try await store.loadAllSessions().filter { !$0.isDemo }
            realOutdoorVO2Samples = try await store.loadOutdoorVO2Samples()
            if preferences.isDemoModeEnabled {
                populateDemoCohortIfNeeded()
            }
            await refreshStorageSummary()
            recomputeAnalytics()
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
                detail: "You can still record Bluetooth FTMS treadmill sessions or log manual console totals."
            )
            return
        }

        do {
            statusNotice = AppStatusNotice(tone: .syncing, message: "Requesting read-only Apple Health access…")
            healthAuthState = try await healthService.requestReadAuthorization()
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

    public func syncHealthKit(forceFullRefresh: Bool = false) async {
        guard healthService.isHealthDataAvailable else {
            healthAuthState = .notAvailableOnDevice
            return
        }
        guard !isSyncingHealth else { return }

        isSyncingHealth = true
        defer { isSyncingHealth = false }

        do {
            let summary = try await HealthSyncCoordinator.performSync(
                healthService: healthService,
                store: store,
                forceFullRefresh: forceFullRefresh,
                now: nowProvider()
            )
            realSessions = try await store.loadAllSessions().filter { !$0.isDemo }
            realOutdoorVO2Samples = try await store.loadOutdoorVO2Samples()
            lastHealthSyncAt = summary.syncedAt
            reconciliationNotices = summary.reconciliation.notices
            if healthAuthState == .notRequested {
                healthAuthState = .requested
            }

            if preferences.profile.ageYears == nil, let detectedAge = summary.detectedAgeYears {
                preferences.profile.ageYears = detectedAge
                try? await store.savePreferences(preferences)
            }

            await refreshStorageSummary()
            recomputeAnalytics()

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
        recomputeAnalytics()
    }

    public func resetDemoData() {
        let cohort = demoGenerator.generateCohort(referenceDate: nowProvider())
        demoSessions = cohort.sessions
        demoOutdoorVO2Samples = cohort.outdoorVO2Samples
        demoProfile = cohort.demoProfile
        recomputeAnalytics()
    }

    public func updateUnits(_ units: UnitPreference) async {
        preferences.units = units
        try? await store.savePreferences(preferences)
        recomputeAnalytics()
    }

    public func updateAppearance(_ appearance: AppearancePreference) async {
        preferences.appearance = appearance
        try? await store.savePreferences(preferences)
    }

    public func updateProfile(_ profile: UserPhysiologyProfile) async {
        preferences.profile = profile
        try? await store.savePreferences(preferences)
        recomputeAnalytics()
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
                : (preferences.profile.preferredTreadmillLabel ?? "Manual Console"),
            manualEntry: entry,
            totalDistanceMeters: entry.totalDistanceMeters,
            totalDistanceProvenance: .manualInput
        )

        var updated: MatchedRunSession
        if let sessionID, var existing = session(byID: sessionID) {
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
        merged.isDemo = workoutSession.isDemo || treadmillSessionWrapper.isDemo
        merged.createdAt = min(workoutSession.createdAt, treadmillSessionWrapper.createdAt)
        merged.updatedAt = now

        try await upsertSession(merged)
        if treadmillSessionWrapper.id != merged.id {
            try await deleteSession(id: treadmillSessionWrapper.id)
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
        if isDemoMode {
            demoSessions.removeAll { $0.id == id }
        } else {
            try await store.deleteSession(id: id)
            realSessions.removeAll { $0.id == id }
            await refreshStorageSummary()
        }
        recomputeAnalytics()
    }

    public func deleteAllRealSessions() async throws {
        try await store.deleteAllRealSessions()
        realSessions = []
        await refreshStorageSummary()
        recomputeAnalytics()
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
        if isDemoMode || session.isDemo {
            if let idx = demoSessions.firstIndex(where: { $0.id == session.id }) {
                demoSessions[idx] = session
            } else {
                demoSessions.insert(session, at: 0)
            }
        } else {
            try await store.saveSession(session)
            if let idx = realSessions.firstIndex(where: { $0.id == session.id }) {
                realSessions[idx] = session
            } else {
                realSessions.insert(session, at: 0)
            }
            await refreshStorageSummary()
        }
        recomputeAnalytics()
    }

    private func populateDemoCohortIfNeeded() {
        guard demoSessions.isEmpty else { return }
        let cohort = demoGenerator.generateCohort(referenceDate: nowProvider())
        demoSessions = cohort.sessions
        demoOutdoorVO2Samples = cohort.outdoorVO2Samples
        demoProfile = cohort.demoProfile
    }

    private func refreshStorageSummary() async {
        if let localStore = store as? LocalSessionStore {
            storageSummary = await localStore.storageSummary()
        }
    }

    private func recomputeAnalytics() {
        let sessions = activeSessions
        let profile = activeProfile
        let now = nowProvider()

        var analyses: [UUID: WorkoutAnalysisSnapshot] = [:]
        analyses.reserveCapacity(sessions.count)
        for session in sessions {
            analyses[session.id] = WorkoutAnalyzer.analyze(session: session, profile: profile)
        }
        analysisBySessionID = analyses

        // Prefer longitudinal pooled estimate if available, otherwise fall back to most recent single-run estimate.
        let pooled = VO2MaxEstimator.estimateLongitudinal(sessions: sessions, profile: profile, referenceDate: now)
        if pooled.isAvailable {
            longitudinalVO2Max = pooled
        } else if let recentSingle = sessions.compactMap({ analyses[$0.id]?.vo2Max }).first(where: \.isAvailable) {
            longitudinalVO2Max = recentSingle
        } else {
            longitudinalVO2Max = pooled
        }

        racePredictions = RaceTimePredictor.predict(sessions: sessions, profile: profile, referenceDate: now)
        deviceAgreementSummary = DeviceAgreementAnalyzer.summarize(sessions: sessions)
        runningStats = RecordsAndStatsEngine.summarize(sessions: sessions, units: preferences.units, referenceDate: now)
    }

    private static func exportDateStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }
}
