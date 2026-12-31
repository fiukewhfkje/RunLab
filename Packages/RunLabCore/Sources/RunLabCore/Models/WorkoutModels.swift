import Foundation

public struct SampleSourceMetadata: Codable, Sendable, Equatable, Hashable {
    public var sourceName: String
    public var bundleIdentifier: String
    public var deviceModel: String?
    public var isWatch: Bool

    public init(
        sourceName: String,
        bundleIdentifier: String,
        deviceModel: String? = nil,
        isWatch: Bool = false
    ) {
        self.sourceName = sourceName
        self.bundleIdentifier = bundleIdentifier
        self.deviceModel = deviceModel
        self.isWatch = isWatch
    }
}

public struct TimeIntervalWindow: Codable, Sendable, Equatable, Hashable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = max(start, end)
    }

    public var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }

    public func intersects(_ other: TimeIntervalWindow) -> Bool {
        start < other.end && other.start < end
    }

    public func overlapDuration(with other: TimeIntervalWindow) -> TimeInterval {
        let s = max(start, other.start)
        let e = min(end, other.end)
        return max(0, e.timeIntervalSince(s))
    }
}

public struct HeartRateSample: Codable, Sendable, Equatable, Hashable {
    public var timestamp: Date
    public var bpm: Double
    public var source: SampleSourceMetadata?

    public init(timestamp: Date, bpm: Double, source: SampleSourceMetadata? = nil) {
        self.timestamp = timestamp
        self.bpm = bpm
        self.source = source
    }
}

public struct QuantityIntervalSample: Codable, Sendable, Equatable, Hashable {
    public var start: Date
    public var end: Date
    public var value: Double
    public var source: SampleSourceMetadata?

    public init(start: Date, end: Date, value: Double, source: SampleSourceMetadata? = nil) {
        self.start = start
        self.end = max(start, end)
        self.value = value
        self.source = source
    }

    public var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }
}

public enum WorkoutActivity: Codable, Sendable, Hashable {
    case running, walking, cycling, swimming, hiking, other(String)

    public var name: String {
        switch self {
        case .running: "Run"
        case .walking: "Walk"
        case .cycling: "Cycle"
        case .swimming: "Swim"
        case .hiking: "Hike"
        case .other(let name): name
        }
    }

    public var symbol: String {
        switch self {
        case .running: "figure.run"
        case .walking: "figure.walk"
        case .cycling: "figure.outdoor.cycle"
        case .swimming: "figure.pool.swim"
        case .hiking: "figure.hiking"
        case .other: "figure.mixed.cardio"
        }
    }

    public var isFootActivity: Bool { self == .running || self == .walking || self == .hiking }
    public var supportsTreadmill: Bool { self == .running || self == .walking }
}

public enum IndoorClassification: String, Codable, Sendable, Equatable, Hashable {
    case confirmedIndoor
    case ambiguousNeedsReview
    case confirmedOutdoor
    case unknown
}

public struct HealthKitWorkoutRecord: Codable, Sendable, Equatable, Identifiable {
    public var activity: WorkoutActivity?
    public var id: UUID
    public var startDate: Date
    public var endDate: Date
    public var activeDurationSeconds: TimeInterval
    public var indoorClassification: IndoorClassification
    public var source: SampleSourceMetadata
    public var pauseIntervals: [TimeIntervalWindow]
    public var watchTotalDistanceMeters: Double?
    public var elevationAscendedMeters: Double?
    public var activeKilocalories: Double?
    public var totalKilocalories: Double?
    public var cardioRecoveryBPM: Double?
    public var watchDistanceSamples: [QuantityIntervalSample]
    public var heartRateSamples: [HeartRateSample]
    public var stepCountSamples: [QuantityIntervalSample]
    public var watchStrideLengthSamples: [QuantityIntervalSample]
    public var watchRunningSpeedSamples: [QuantityIntervalSample]
    public var watchGroundContactTimeSamples: [QuantityIntervalSample]
    public var lastSyncedAt: Date

    public init(
        id: UUID = UUID(),
        startDate: Date,
        endDate: Date,
        activeDurationSeconds: TimeInterval? = nil,
        indoorClassification: IndoorClassification = .confirmedIndoor,
        source: SampleSourceMetadata = SampleSourceMetadata(
            sourceName: "Apple Watch",
            bundleIdentifier: "com.apple.health.workout",
            deviceModel: "Watch",
            isWatch: true
        ),
        pauseIntervals: [TimeIntervalWindow] = [],
        watchTotalDistanceMeters: Double? = nil,
        elevationAscendedMeters: Double? = nil,
        activeKilocalories: Double? = nil,
        totalKilocalories: Double? = nil,
        cardioRecoveryBPM: Double? = nil,
        watchDistanceSamples: [QuantityIntervalSample] = [],
        heartRateSamples: [HeartRateSample] = [],
        stepCountSamples: [QuantityIntervalSample] = [],
        watchStrideLengthSamples: [QuantityIntervalSample] = [],
        watchRunningSpeedSamples: [QuantityIntervalSample] = [],
        watchGroundContactTimeSamples: [QuantityIntervalSample] = [],
        lastSyncedAt: Date = Date()
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        let totalElapsed = max(0, endDate.timeIntervalSince(startDate))
        let paused = pauseIntervals.reduce(0.0) { $0 + $1.duration }
        self.activeDurationSeconds = activeDurationSeconds ?? max(0, totalElapsed - paused)
        self.indoorClassification = indoorClassification
        self.source = source
        self.pauseIntervals = pauseIntervals
        self.watchTotalDistanceMeters = watchTotalDistanceMeters
        self.elevationAscendedMeters = elevationAscendedMeters
        self.activeKilocalories = activeKilocalories
        self.totalKilocalories = totalKilocalories
        self.cardioRecoveryBPM = cardioRecoveryBPM
        self.watchDistanceSamples = watchDistanceSamples
        self.heartRateSamples = heartRateSamples
        self.stepCountSamples = stepCountSamples
        self.watchStrideLengthSamples = watchStrideLengthSamples
        self.watchRunningSpeedSamples = watchRunningSpeedSamples
        self.watchGroundContactTimeSamples = watchGroundContactTimeSamples
        self.lastSyncedAt = lastSyncedAt
    }

    public var window: TimeIntervalWindow {
        TimeIntervalWindow(start: startDate, end: endDate)
    }
}

public struct OutdoorVO2MaxSample: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    public var vo2MaxMLKgMin: Double
    public var sourceName: String

    public init(id: UUID = UUID(), date: Date, vo2MaxMLKgMin: Double, sourceName: String = "Apple Health") {
        self.id = id
        self.date = date
        self.vo2MaxMLKgMin = vo2MaxMLKgMin
        self.sourceName = sourceName
    }
}

public struct TreadmillFeatureFlags: Codable, Sendable, Equatable, Hashable {
    public var rawMachineFeatures: UInt32
    public var rawTargetSettingFeatures: UInt32

    public init(rawMachineFeatures: UInt32 = 0, rawTargetSettingFeatures: UInt32 = 0) {
        self.rawMachineFeatures = rawMachineFeatures
        self.rawTargetSettingFeatures = rawTargetSettingFeatures
    }

    public var supportsAverageSpeed: Bool { (rawMachineFeatures & (1 << 0)) != 0 }
    public var supportsCadence: Bool { (rawMachineFeatures & (1 << 1)) != 0 }
    public var supportsTotalDistance: Bool { (rawMachineFeatures & (1 << 2)) != 0 }
    public var supportsInclination: Bool { (rawMachineFeatures & (1 << 3)) != 0 }
    public var supportsElevationGain: Bool { (rawMachineFeatures & (1 << 4)) != 0 }
    public var supportsPace: Bool { (rawMachineFeatures & (1 << 5)) != 0 }
    public var supportsStepCount: Bool { (rawMachineFeatures & (1 << 6)) != 0 }
    public var supportsExpendedEnergy: Bool { (rawMachineFeatures & (1 << 9)) != 0 }
    public var supportsHeartRate: Bool { (rawMachineFeatures & (1 << 10)) != 0 }
    public var supportsElapsedTime: Bool { (rawMachineFeatures & (1 << 12)) != 0 }
    public var supportsForceAndPower: Bool { (rawMachineFeatures & (1 << 15)) != 0 }
}

public struct TreadmillSample: Codable, Sendable, Equatable, Hashable {
    public var timestamp: Date
    public var elapsedMonotonicSeconds: TimeInterval
    /// Instantaneous speed in meters per second (nil if omitted in a split packet or unavailable).
    public var speedMetersPerSecond: Double?
    public var averageSpeedMetersPerSecond: Double?
    /// Incline in percent (e.g., 2.5 means +2.5% grade; nil if unavailable or 0x7FFF sentinel).
    public var inclinePercent: Double?
    public var rampAngleDegrees: Double?
    /// Monotonically accumulated distance in meters across counter resets (or directly reported if monotonic).
    public var cumulativeDistanceMeters: Double?
    public var positiveElevationGainMeters: Double?
    public var negativeElevationGainMeters: Double?
    public var treadmillHeartRateBPM: Double?
    public var elapsedTreadmillSeconds: TimeInterval?
    public var powerWatts: Double?
    public var qualityFlag: QualityFlag
    public var distanceProvenance: MeasurementProvenance

    public init(
        timestamp: Date,
        elapsedMonotonicSeconds: TimeInterval,
        speedMetersPerSecond: Double? = nil,
        averageSpeedMetersPerSecond: Double? = nil,
        inclinePercent: Double? = nil,
        rampAngleDegrees: Double? = nil,
        cumulativeDistanceMeters: Double? = nil,
        positiveElevationGainMeters: Double? = nil,
        negativeElevationGainMeters: Double? = nil,
        treadmillHeartRateBPM: Double? = nil,
        elapsedTreadmillSeconds: TimeInterval? = nil,
        powerWatts: Double? = nil,
        qualityFlag: QualityFlag = .good,
        distanceProvenance: MeasurementProvenance = .treadmillMeasured
    ) {
        self.timestamp = timestamp
        self.elapsedMonotonicSeconds = elapsedMonotonicSeconds
        self.speedMetersPerSecond = speedMetersPerSecond
        self.averageSpeedMetersPerSecond = averageSpeedMetersPerSecond
        self.inclinePercent = inclinePercent
        self.rampAngleDegrees = rampAngleDegrees
        self.cumulativeDistanceMeters = cumulativeDistanceMeters
        self.positiveElevationGainMeters = positiveElevationGainMeters
        self.negativeElevationGainMeters = negativeElevationGainMeters
        self.treadmillHeartRateBPM = treadmillHeartRateBPM
        self.elapsedTreadmillSeconds = elapsedTreadmillSeconds
        self.powerWatts = powerWatts
        self.qualityFlag = qualityFlag
        self.distanceProvenance = distanceProvenance
    }
}

public enum TreadmillCaptureMode: String, Codable, Sendable, Equatable, Hashable {
    case ftmsLive = "ftms_live"
    case manualConsole = "manual_console"
    case syntheticDemo = "synthetic_demo"
}

public struct ManualConsoleEntry: Codable, Sendable, Equatable, Hashable {
    public var totalDistanceMeters: Double
    public var averageInclinePercent: Double?
    public var constantSpeedMetersPerSecond: Double?
    public var isConfirmedConstantWorkload: Bool
    public var machineLabel: String?
    public var calibrationNotes: String?
    public var fanOn: Bool?
    public var railUseNoted: Bool?
    public var enteredAt: Date

    public init(
        totalDistanceMeters: Double,
        averageInclinePercent: Double? = nil,
        constantSpeedMetersPerSecond: Double? = nil,
        isConfirmedConstantWorkload: Bool = false,
        machineLabel: String? = nil,
        calibrationNotes: String? = nil,
        fanOn: Bool? = nil,
        railUseNoted: Bool? = nil,
        enteredAt: Date = Date()
    ) {
        self.totalDistanceMeters = totalDistanceMeters
        self.averageInclinePercent = averageInclinePercent
        self.constantSpeedMetersPerSecond = constantSpeedMetersPerSecond
        self.isConfirmedConstantWorkload = isConfirmedConstantWorkload
        self.machineLabel = machineLabel
        self.calibrationNotes = calibrationNotes
        self.fanOn = fanOn
        self.railUseNoted = railUseNoted
        self.enteredAt = enteredAt
    }
}

public struct TreadmillSessionRecord: Codable, Sendable, Equatable, Identifiable {
    public var activity: WorkoutActivity?
    public var id: UUID
    public var startDate: Date
    public var endDate: Date
    public var captureMode: TreadmillCaptureMode
    /// Sanitized non-PII treadmill model/label (never serial number or BLE MAC address).
    public var machineLabel: String
    public var featureFlags: TreadmillFeatureFlags?
    public var samples: [TreadmillSample]
    var uninterruptedDuration: TimeInterval {
        SourceDeduplicator.subtractWindows(from: [window], removing: interruptionIntervals).reduce(0) { $0 + $1.duration }
    }

    public var interruptionIntervals: [TimeIntervalWindow]
    public var counterResetTimestamps: [Date]
    public var manualEntry: ManualConsoleEntry?
    public var totalDistanceMeters: Double?
    public var totalDistanceProvenance: MeasurementProvenance
    public var parserWarnings: [String]

    public init(
        id: UUID = UUID(),
        startDate: Date,
        endDate: Date,
        captureMode: TreadmillCaptureMode,
        machineLabel: String = "FTMS Treadmill",
        featureFlags: TreadmillFeatureFlags? = nil,
        samples: [TreadmillSample] = [],
        interruptionIntervals: [TimeIntervalWindow] = [],
        counterResetTimestamps: [Date] = [],
        manualEntry: ManualConsoleEntry? = nil,
        totalDistanceMeters: Double? = nil,
        totalDistanceProvenance: MeasurementProvenance = .treadmillMeasured,
        parserWarnings: [String] = []
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.captureMode = captureMode
        self.machineLabel = machineLabel
        self.featureFlags = featureFlags
        self.samples = samples
        self.interruptionIntervals = interruptionIntervals
        self.counterResetTimestamps = counterResetTimestamps
        self.manualEntry = manualEntry
        self.totalDistanceMeters = totalDistanceMeters
        self.totalDistanceProvenance = totalDistanceProvenance
        self.parserWarnings = parserWarnings
    }

    public var window: TimeIntervalWindow {
        TimeIntervalWindow(start: startDate, end: endDate)
    }

    public var hasInclineTelemetry: Bool {
        samples.contains { $0.inclinePercent != nil } || manualEntry?.averageInclinePercent != nil
    }
}

public struct SessionMatchMetadata: Codable, Sendable, Equatable, Hashable {
    public var overlapSeconds: TimeInterval
    public var overlapRatio: Double
    public var clockOffsetSeconds: TimeInterval
    public var userConfirmed: Bool
    public var confirmedAt: Date?
    public var matchedMovingIntervals: [TimeIntervalWindow]
    public var warnings: [String]

    public init(
        overlapSeconds: TimeInterval,
        overlapRatio: Double,
        clockOffsetSeconds: TimeInterval = 0,
        userConfirmed: Bool = false,
        confirmedAt: Date? = nil,
        matchedMovingIntervals: [TimeIntervalWindow] = [],
        warnings: [String] = []
    ) {
        self.overlapSeconds = overlapSeconds
        self.overlapRatio = overlapRatio
        self.clockOffsetSeconds = clockOffsetSeconds
        self.userConfirmed = userConfirmed
        self.confirmedAt = confirmedAt
        self.matchedMovingIntervals = matchedMovingIntervals
        self.warnings = warnings
    }
}

public struct MatchedRunSession: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var notes: String?
    public var healthKitWorkout: HealthKitWorkoutRecord?
    public var treadmillSession: TreadmillSessionRecord?
    public var matchMetadata: SessionMatchMetadata?
    public var isDemo: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String = "Indoor Run",
        notes: String? = nil,
        healthKitWorkout: HealthKitWorkoutRecord? = nil,
        treadmillSession: TreadmillSessionRecord? = nil,
        matchMetadata: SessionMatchMetadata? = nil,
        isDemo: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.healthKitWorkout = healthKitWorkout
        self.treadmillSession = treadmillSession
        self.matchMetadata = matchMetadata
        self.isDemo = isDemo
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var startDate: Date {
        if let hk = healthKitWorkout?.startDate, let tm = treadmillSession?.startDate {
            return min(hk, tm)
        }
        return healthKitWorkout?.startDate ?? treadmillSession?.startDate ?? createdAt
    }

    public var endDate: Date {
        if let hk = healthKitWorkout?.endDate, let tm = treadmillSession?.endDate {
            return max(hk, tm)
        }
        return healthKitWorkout?.endDate ?? treadmillSession?.endDate ?? startDate
    }

    public var activeDurationSeconds: TimeInterval {
        if let intervals = matchMetadata?.matchedMovingIntervals, !intervals.isEmpty {
            return intervals.reduce(0.0) { $0 + $1.duration }
        }
        if let hk = healthKitWorkout {
            return hk.activeDurationSeconds
        }
        if let tm = treadmillSession {
            return tm.uninterruptedDuration
        }
        return 0
    }

    public var primaryDistanceMeters: (value: Double, provenance: MeasurementProvenance)? {
        if let manual = treadmillSession?.manualEntry?.totalDistanceMeters, manual > 0 {
            return (manual, .manualInput)
        }
        if let tmDist = treadmillSession?.totalDistanceMeters, tmDist > 0 {
            return (tmDist, treadmillSession?.totalDistanceProvenance ?? .treadmillMeasured)
        }
        if let lastSampleDist = treadmillSession?.samples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters, lastSampleDist > 0 {
            return (lastSampleDist, treadmillSession?.totalDistanceProvenance ?? .treadmillMeasured)
        }
        if let watchDist = healthKitWorkout?.watchTotalDistanceMeters, watchDist > 0 {
            return (watchDist, .watchMeasured)
        }
        return nil
    }

    public var isMatched: Bool {
        healthKitWorkout != nil && treadmillSession != nil
    }
}


public extension MatchedRunSession {
    var activity: WorkoutActivity {
        if let watch = healthKitWorkout { return watch.activity ?? .running }
        return treadmillSession?.activity ?? .running
    }

    var isRun: Bool { activity == .running }
    var isIndoorRun: Bool { isRun && isIndoorFootWorkout }
    var isIndoorFootWorkout: Bool {
        activity.supportsTreadmill && (healthKitWorkout?.indoorClassification ?? .confirmedIndoor) == .confirmedIndoor
    }

    var activityTitle: String {
        guard activity.supportsTreadmill || activity == .cycling else { return activity.name }
        switch healthKitWorkout?.indoorClassification ?? .confirmedIndoor {
        case .confirmedIndoor: return "Indoor " + activity.name
        case .confirmedOutdoor: return "Outdoor " + activity.name
        default: return activity.name
        }
    }
}
