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
    public let startDate: Date
    public let endDate: Date
    public let vo2MaxMLKgMin: Double

    public init(sessionID: UUID, startDate: Date, endDate: Date, vo2MaxMLKgMin: Double) {
        self.sessionID = sessionID
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.vo2MaxMLKgMin = vo2MaxMLKgMin
    }
}

public protocol HealthKitServiceProtocol: Sendable {
    var isHealthDataAvailable: Bool { get }
    func requestReadAuthorization() async throws -> HealthAuthorizationState
    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta
    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord]
    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample]
    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async
    func startObservingWorkouts(onChange: @escaping @Sendable () -> Void) async
    func stopObservingWorkouts() async
}

public extension HealthKitServiceProtocol {
    func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async {}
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
    public var name: String
    public var rssi: Int
    public var advertisesFTMS: Bool

    public init(id: UUID, name: String, rssi: Int, advertisesFTMS: Bool) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.advertisesFTMS = advertisesFTMS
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
    func startScanning(includeAllDevices: Bool) async
    func stopScanning() async
    func connect(to deviceID: UUID) async
    func disconnect() async
    @MainActor func beginSession()
    func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord?
}

extension TreadmillBLEClientProtocol {
    @MainActor public func beginSession() {}
    public func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord? { nil }
}

public protocol SessionStoreProtocol: Sendable {
    func loadAllSessions() async throws -> [MatchedRunSession]
    func saveSession(_ session: MatchedRunSession) async throws
    func deleteSession(id: UUID) async throws
    func deleteAllRealSessions() async throws
    func loadPreferences() async throws -> AppPreferences
    func savePreferences(_ preferences: AppPreferences) async throws
    func loadHealthKitAnchor() async throws -> Data?
    func saveHealthKitAnchor(_ data: Data?) async throws
    func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample]
    func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws
}
