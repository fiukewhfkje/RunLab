import Foundation

public enum HealthAuthorizationState: String, Codable, Sendable, Equatable {
    case notAvailableOnDevice
    case notRequested
    case requested
    case failed
}

public struct HealthSyncDelta: Sendable, Equatable {
    public var addedOrUpdatedWorkouts: [HealthKitWorkoutRecord]
    public var deletedWorkoutIDs: [UUID]
    public var outdoorVO2MaxSamples: [OutdoorVO2MaxSample]
    public var didFetchOutdoorVO2Max: Bool
    public var detectedAgeYears: Int?
    public var detectedRestingHeartRateBPM: Double?
    public var newAnchorData: Data?
    public var syncedAt: Date

    public init(
        addedOrUpdatedWorkouts: [HealthKitWorkoutRecord] = [],
        deletedWorkoutIDs: [UUID] = [],
        outdoorVO2MaxSamples: [OutdoorVO2MaxSample] = [],
        didFetchOutdoorVO2Max: Bool = false,
        detectedAgeYears: Int? = nil,
        detectedRestingHeartRateBPM: Double? = nil,
        newAnchorData: Data? = nil,
        syncedAt: Date = Date()
    ) {
        self.addedOrUpdatedWorkouts = addedOrUpdatedWorkouts
        self.deletedWorkoutIDs = deletedWorkoutIDs
        self.outdoorVO2MaxSamples = outdoorVO2MaxSamples
        self.didFetchOutdoorVO2Max = didFetchOutdoorVO2Max
        self.detectedAgeYears = detectedAgeYears
        self.detectedRestingHeartRateBPM = detectedRestingHeartRateBPM
        self.newAnchorData = newAnchorData
        self.syncedAt = syncedAt
    }
}

public struct IndoorVO2HealthSample: Sendable, Equatable {
    public let sessionID: UUID
    public let localSessionID: UUID
    public let startDate: Date
    public let endDate: Date
    public let vo2MaxMLKgMin: Double

    public init(sessionID: UUID, localSessionID: UUID, startDate: Date, endDate: Date, vo2MaxMLKgMin: Double) {
        self.localSessionID = localSessionID
        self.sessionID = sessionID
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.vo2MaxMLKgMin = vo2MaxMLKgMin
    }
}

extension IndoorVO2HealthSample {
    public func syncKey(savedValues: [String: Double], legacyKeys: inout [String: String]) -> String {
        let workoutKey = sessionID.uuidString
        let localKey = localSessionID.uuidString
        if savedValues[workoutKey] != nil { return workoutKey }
        if let previous = legacyKeys[workoutKey] { return previous }
        guard savedValues[localKey] != nil else { return workoutKey }
        legacyKeys[workoutKey] = localKey
        return localKey
    }
}

public enum IndoorVO2ExportResult: Sendable, Equatable {
    case saved(count: Int, skippedCount: Int, savedAt: Date)
    case upToDate(skippedCount: Int, checkedAt: Date)
    case noEligibleSamples
    case healthDataUnavailable
    case writePermissionNotDetermined
    case writePermissionDenied
    case versionLimitReached
    case notSupported
    case failed(message: String, at: Date)
}

public enum IndoorVO2ExportStatus: Sendable, Equatable {
    case idle
    case exporting
    case disabled
    case demoMode
    case healthDataUnavailable
    case noEligibleSamples
    case saved(count: Int, skippedCount: Int, at: Date)
    case upToDate(skippedCount: Int, at: Date)
    case writePermissionNotDetermined
    case writePermissionDenied
    case versionLimitReached
    case notSupported
    case failed(message: String, at: Date)

    public var isFailure: Bool {
        switch self {
        case .writePermissionNotDetermined, .writePermissionDenied,
             .versionLimitReached, .notSupported, .failed:
            return true
        case .idle, .exporting, .disabled, .demoMode,
             .healthDataUnavailable, .noEligibleSamples, .saved, .upToDate:
            return false
        }
    }

    public var canRetry: Bool {
        switch self {
        case .writePermissionNotDetermined, .writePermissionDenied, .failed:
            return true
        case .idle, .exporting, .disabled, .demoMode, .healthDataUnavailable,
             .noEligibleSamples, .saved, .upToDate, .versionLimitReached, .notSupported:
            return false
        }
    }
}

public protocol HealthKitServiceProtocol: Sendable {
    var isHealthDataAvailable: Bool { get }
    func requestReadAuthorization() async throws -> HealthAuthorizationState
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta
    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord]
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample]
    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async -> IndoorVO2ExportResult
}

public extension HealthKitServiceProtocol {
    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: forceFullRefresh ? nil : anchorData)
    }

    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async -> IndoorVO2ExportResult {
        guard isHealthDataAvailable else { return .healthDataUnavailable }
        guard !samples.isEmpty else { return .noEligibleSamples }
        return .notSupported
    }
}

public protocol SessionStoreProtocol: Sendable {
    func loadAllSessions() async throws -> [MatchedRunSession]
    func applyHealthChange(id: UUID, expected: MatchedRunSession?, replacement: MatchedRunSession?) async throws
    func saveSession(_ session: MatchedRunSession) async throws
    func deleteSession(id: UUID) async throws
    func deleteAllRealSessions() async throws
    func loadPreferences() async throws -> AppPreferences
    func savePreferences(_ preferences: AppPreferences) async throws
    func loadHealthKitAnchor() async throws -> Data?
    func saveHealthKitAnchor(_ data: Data?) async throws
    func loadHiddenHealthKitWorkoutIDs() async throws -> Set<UUID>
    func saveHiddenHealthKitWorkoutIDs(_ ids: Set<UUID>) async throws
    func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample]
    func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws
}

extension SessionStoreProtocol {
    public func applyHealthChange(id: UUID, expected: MatchedRunSession?, replacement: MatchedRunSession?) async throws {
        if let replacement {
            try await saveSession(replacement)
        } else {
            try await deleteSession(id: id)
        }
    }
}
