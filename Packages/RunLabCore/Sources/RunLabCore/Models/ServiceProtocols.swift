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

public enum BLEConnectionState: Sendable, Equatable {
    case poweredOff
    case unauthorized
    case unsupported
    case idle
    case scanning
    case connecting(deviceName: String)
    case connected(deviceName: String)
    case reconnecting(deviceName: String)
    case disconnected(reason: String?)
}

public struct DiscoveredTreadmill: Sendable, Equatable, Identifiable {
    public var id: UUID
    public let deviceName: String?
    public var rssi: Int
    public var advertisesFTMS: Bool

    public var name: String {
        deviceName ?? "Unnamed device · \(id.uuidString.prefix(4))"
    }

    public init(id: UUID, name: String?, rssi: Int, advertisesFTMS: Bool) {
        self.id = id
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deviceName = trimmed?.isEmpty == false ? trimmed : nil
        self.rssi = rssi
        self.advertisesFTMS = advertisesFTMS
    }

    private var priority: Int {
        let key = deviceName?.lowercased().filter { $0.isLetter || $0.isNumber } ?? ""
        if key.contains("bowflext6") || key.contains("treadmill") || key.contains("walkingpad") {
            return 0
        }
        if advertisesFTMS { return 1 }
        return deviceName == nil ? 3 : 2
    }

    public static func scanOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        let left = lhs.priority
        let right = rhs.priority
        if left != right { return left < right }
        if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

public struct BLEDiagnosticPacket: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var receivedAt: Date
    public var characteristicUUID: String
    public var rawHex: String
    public var summary: String
    public var warning: String?

    public init(
        id: UUID = UUID(),
        receivedAt: Date = Date(),
        characteristicUUID: String,
        rawHex: String,
        summary: String,
        warning: String? = nil
    ) {
        self.id = id
        self.receivedAt = receivedAt
        self.characteristicUUID = characteristicUUID
        self.rawHex = rawHex
        self.summary = summary
        self.warning = warning
    }
}

public enum BLEClientEvent: Sendable, Equatable {
    case stateChanged(BLEConnectionState)
    case discovered([DiscoveredTreadmill])
    case featureFlagsRead(TreadmillFeatureFlags)
    case sampleReceived(TreadmillSample)
    case diagnosticPacket(BLEDiagnosticPacket)
    case signalStale(since: Date)
    case signalResumed(at: Date)
}

public protocol TreadmillBLEClientProtocol: Sendable {
    func events() -> AsyncStream<BLEClientEvent>
    func startScanning() async
    func stopScanning() async
    func connect(to deviceID: UUID) async
    func disconnect() async
    @MainActor func resumeConnection()
    @MainActor func beginSession()
    func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord?
}

extension TreadmillBLEClientProtocol {
    @MainActor public func resumeConnection() {}
    @MainActor public func beginSession() {}
    public func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord? { nil }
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
