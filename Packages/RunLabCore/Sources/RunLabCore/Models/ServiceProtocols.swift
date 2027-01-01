import Foundation

public enum HealthAuthorizationState: String, Codable, Sendable, Equatable {
    case notAvailableOnDevice
    case notRequested
    case requested
    case failed
}

public enum HealthWriteAuthorizationStatus: String, Codable, Sendable, Equatable {
    case unavailable
    case notDetermined
    case denied
    case authorized
}

public enum ManualHealthWriteError: Error, Sendable, Equatable, LocalizedError {
    case unavailable
    case permissionDenied
    case authorizationStatusUnknown
    case invalidWorkout
    case unownedWorkout
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            "Apple Health is unavailable on this device."
        case .permissionDenied:
            "Allow RunLab to write Workouts and Walking + Running Distance in Health."
        case .authorizationStatusUnknown:
            "Apple Health couldn’t check write access. Try again."
        case .invalidWorkout:
            "Enter a valid run or walk with a positive distance and duration."
        case .unownedWorkout:
            "RunLab can only remove manual workouts it saved."
        case .saveFailed:
            "Apple Health couldn’t save this workout."
        }
    }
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

public protocol HealthKitServiceProtocol: Sendable {
    var isHealthDataAvailable: Bool { get }
    func saveManualWorkout(_ session: MatchedRunSession) async throws -> UUID
    func deleteManualWorkout(id: UUID) async throws
    func requestReadAuthorization() async throws -> HealthAuthorizationState
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta
    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord]
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample]
}

public extension HealthKitServiceProtocol {
    func saveManualWorkout(_ session: MatchedRunSession) async throws -> UUID {
        throw LocalStoreError.writeFailed("Apple Health is unavailable.")
    }

    func deleteManualWorkout(id: UUID) async throws {
        throw LocalStoreError.writeFailed("Apple Health is unavailable.")
    }

    func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: forceFullRefresh ? nil : anchorData)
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
