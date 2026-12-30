import Foundation

public struct SynchronizedTracePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var elapsedSeconds: TimeInterval
    public var timestamp: Date
    public var heartRateBPM: Double?
    public var speedMetersPerSecond: Double?
    public var inclinePercent: Double?
    public var estimatedVO2MLKgMin: Double?
    public var isGap: Bool
    public var qualityFlag: QualityFlag

    public init(
        id: Int,
        elapsedSeconds: TimeInterval,
        timestamp: Date,
        heartRateBPM: Double? = nil,
        speedMetersPerSecond: Double? = nil,
        inclinePercent: Double? = nil,
        estimatedVO2MLKgMin: Double? = nil,
        isGap: Bool = false,
        qualityFlag: QualityFlag = .good
    ) {
        self.id = id
        self.elapsedSeconds = elapsedSeconds
        self.timestamp = timestamp
        self.heartRateBPM = heartRateBPM
        self.speedMetersPerSecond = speedMetersPerSecond
        self.inclinePercent = inclinePercent
        self.estimatedVO2MLKgMin = estimatedVO2MLKgMin
        self.isGap = isGap
        self.qualityFlag = qualityFlag
    }
}

public struct VO2MaxStagePoint: Codable, Sendable, Equatable, Hashable {
    public var sessionID: UUID
    public var speedKmh: Double
    public var inclinePercent: Double
    public var meanHeartRateBPM: Double
    public var estimatedVO2MLKgMin: Double
    public var durationSeconds: TimeInterval

    public init(
        sessionID: UUID,
        speedKmh: Double,
        inclinePercent: Double,
        meanHeartRateBPM: Double,
        estimatedVO2MLKgMin: Double,
        durationSeconds: TimeInterval
    ) {
        self.sessionID = sessionID
        self.speedKmh = speedKmh
        self.inclinePercent = inclinePercent
        self.meanHeartRateBPM = meanHeartRateBPM
        self.estimatedVO2MLKgMin = estimatedVO2MLKgMin
        self.durationSeconds = durationSeconds
    }
}

public struct VO2MaxEstimate: Codable, Sendable, Equatable {
    public var vo2MaxMLKgMin: Double
    public var lowerBoundMLKgMin: Double
    public var upperBoundMLKgMin: Double
    public var standardErrorMLKgMin: Double
    public var assumedMaxHeartRateBPM: Double
    public var maxHeartRateSource: String
    public var slopeVO2PerBPM: Double
    public var interceptVO2: Double
    public var rSquared: Double
    public var heartRateSpanBPM: Double
    public var stageCount: Int
    public var pooledSessionCount: Int
    public var stages: [VO2MaxStagePoint]
    public var isTeenExploratory: Bool

    public init(
        vo2MaxMLKgMin: Double,
        lowerBoundMLKgMin: Double,
        upperBoundMLKgMin: Double,
        standardErrorMLKgMin: Double,
        assumedMaxHeartRateBPM: Double,
        maxHeartRateSource: String,
        slopeVO2PerBPM: Double,
        interceptVO2: Double,
        rSquared: Double,
        heartRateSpanBPM: Double,
        stageCount: Int,
        pooledSessionCount: Int,
        stages: [VO2MaxStagePoint],
        isTeenExploratory: Bool
    ) {
        self.vo2MaxMLKgMin = vo2MaxMLKgMin
        self.lowerBoundMLKgMin = lowerBoundMLKgMin
        self.upperBoundMLKgMin = upperBoundMLKgMin
        self.standardErrorMLKgMin = standardErrorMLKgMin
        self.assumedMaxHeartRateBPM = assumedMaxHeartRateBPM
        self.maxHeartRateSource = maxHeartRateSource
        self.slopeVO2PerBPM = slopeVO2PerBPM
        self.interceptVO2 = interceptVO2
        self.rSquared = rSquared
        self.heartRateSpanBPM = heartRateSpanBPM
        self.stageCount = stageCount
        self.pooledSessionCount = pooledSessionCount
        self.stages = stages
        self.isTeenExploratory = isTeenExploratory
    }
}

public struct FlatEquivalentResult: Codable, Sendable, Equatable {
    public var actualDistanceMeters: Double
    public var actualDurationSeconds: TimeInterval
    public var estimatedFlatDurationSeconds: TimeInterval
    /// Negative means flat-equivalent time is faster than actual hilly time.
    public var timeDeltaSeconds: TimeInterval
    public var equivalentFlatSpeedMetersPerSecond: Double
    public var equivalentElevationGainMeters: Double
    public var averageInclinePercent: Double
    public var peakInclinePercent: Double

    public init(
        actualDistanceMeters: Double,
        actualDurationSeconds: TimeInterval,
        estimatedFlatDurationSeconds: TimeInterval,
        timeDeltaSeconds: TimeInterval,
        equivalentFlatSpeedMetersPerSecond: Double,
        equivalentElevationGainMeters: Double,
        averageInclinePercent: Double,
        peakInclinePercent: Double
    ) {
        self.actualDistanceMeters = actualDistanceMeters
        self.actualDurationSeconds = actualDurationSeconds
        self.estimatedFlatDurationSeconds = estimatedFlatDurationSeconds
        self.timeDeltaSeconds = timeDeltaSeconds
        self.equivalentFlatSpeedMetersPerSecond = equivalentFlatSpeedMetersPerSecond
        self.equivalentElevationGainMeters = equivalentElevationGainMeters
        self.averageInclinePercent = averageInclinePercent
        self.peakInclinePercent = peakInclinePercent
    }
}

public enum RaceDistance: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case oneMile = "1_mile"
    case fiveK = "5k"
    case tenK = "10k"
    case halfMarathon = "half_marathon"

    public var id: String { rawValue }

    public var meters: Double {
        switch self {
        case .oneMile: 1609.344
        case .fiveK: 5000.0
        case .tenK: 10000.0
        case .halfMarathon: 21097.5
        }
    }

    public var displayName: String {
        switch self {
        case .oneMile: "1 Mile"
        case .fiveK: "5K"
        case .tenK: "10K"
        case .halfMarathon: "Half Marathon"
        }
    }
}

public struct RacePrediction: Codable, Sendable, Equatable, Identifiable {
    public var distance: RaceDistance
    public var predictedSeconds: TimeInterval
    public var optimisticSeconds: TimeInterval
    public var conservativeSeconds: TimeInterval
    public var predictedPaceMetersPerSecond: Double

    public var id: RaceDistance { distance }

    public init(
        distance: RaceDistance,
        predictedSeconds: TimeInterval,
        optimisticSeconds: TimeInterval,
        conservativeSeconds: TimeInterval,
        predictedPaceMetersPerSecond: Double
    ) {
        self.distance = distance
        self.predictedSeconds = predictedSeconds
        self.optimisticSeconds = optimisticSeconds
        self.conservativeSeconds = conservativeSeconds
        self.predictedPaceMetersPerSecond = predictedPaceMetersPerSecond
    }
}

public struct RacePredictionSet: Codable, Sendable, Equatable {
    public var predictions: [RacePrediction]
    public var anchorSessionID: UUID
    public var anchorDate: Date
    public var anchorDistanceMeters: Double
    public var anchorDurationSeconds: TimeInterval
    public var anchorEffortFraction: Double
    public var anchorDescription: String
    public var usesFlatEquivalentAnchor: Bool

    public init(
        predictions: [RacePrediction],
        anchorSessionID: UUID,
        anchorDate: Date,
        anchorDistanceMeters: Double,
        anchorDurationSeconds: TimeInterval,
        anchorEffortFraction: Double,
        anchorDescription: String,
        usesFlatEquivalentAnchor: Bool
    ) {
        self.predictions = predictions
        self.anchorSessionID = anchorSessionID
        self.anchorDate = anchorDate
        self.anchorDistanceMeters = anchorDistanceMeters
        self.anchorDurationSeconds = anchorDurationSeconds
        self.anchorEffortFraction = anchorEffortFraction
        self.anchorDescription = anchorDescription
        self.usesFlatEquivalentAnchor = usesFlatEquivalentAnchor
    }
}

public struct CardiacDriftResult: Codable, Sendable, Equatable {
    /// Percentage drift: 100 * (lateMeanHR / earlyMeanHR - 1).
    public var driftPercent: Double
    public var earlyHalfMeanHRBPM: Double
    public var lateHalfMeanHRBPM: Double
    public var steadyDurationSeconds: TimeInterval
    public var binWidthSeconds: TimeInterval
    public var earlyHalfBinCoverage: Double
    public var lateHalfBinCoverage: Double

    public init(
        driftPercent: Double,
        earlyHalfMeanHRBPM: Double,
        lateHalfMeanHRBPM: Double,
        steadyDurationSeconds: TimeInterval,
        binWidthSeconds: TimeInterval = 30,
        earlyHalfBinCoverage: Double,
        lateHalfBinCoverage: Double
    ) {
        self.driftPercent = driftPercent
        self.earlyHalfMeanHRBPM = earlyHalfMeanHRBPM
        self.lateHalfMeanHRBPM = lateHalfMeanHRBPM
        self.steadyDurationSeconds = steadyDurationSeconds
        self.binWidthSeconds = binWidthSeconds
        self.earlyHalfBinCoverage = earlyHalfBinCoverage
        self.lateHalfBinCoverage = lateHalfBinCoverage
    }
}

public struct EfficiencyResult: Codable, Sendable, Equatable {
    public var metersPerBeat: Double
    public var meanSpeedMetersPerMinute: Double
    public var meanHeartRateBPM: Double
    public var averageInclinePercent: Double?

    public init(
        metersPerBeat: Double,
        meanSpeedMetersPerMinute: Double,
        meanHeartRateBPM: Double,
        averageInclinePercent: Double?
    ) {
        self.metersPerBeat = metersPerBeat
        self.meanSpeedMetersPerMinute = meanSpeedMetersPerMinute
        self.meanHeartRateBPM = meanHeartRateBPM
        self.averageInclinePercent = averageInclinePercent
    }
}

public struct BiomechanicsResult: Codable, Sendable, Equatable {
    /// Single footfalls per active minute.
    public var cadenceStepsPerMinute: Double
    /// Matched treadmill meters / steps (nil when treadmill distance is absent or step coverage is invalid).
    public var averageStepLengthMeters: Double?
    public var totalSteps: Double
    public var stepSourceName: String

    public init(
        cadenceStepsPerMinute: Double,
        averageStepLengthMeters: Double?,
        totalSteps: Double,
        stepSourceName: String
    ) {
        self.cadenceStepsPerMinute = cadenceStepsPerMinute
        self.averageStepLengthMeters = averageStepLengthMeters
        self.totalSteps = totalSteps
        self.stepSourceName = stepSourceName
    }
}

public struct DetectedInterval: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var startOffsetSeconds: TimeInterval
    public var endOffsetSeconds: TimeInterval
    public var durationSeconds: TimeInterval
    public var distanceMeters: Double
    public var meanSpeedMetersPerSecond: Double
    public var meanInclinePercent: Double?
    public var meanHeartRateBPM: Double?
    public var peakHeartRateBPM: Double?
    public var heartRateRecovery30sBPM: Double?
    public var heartRateRecovery60sBPM: Double?

    public init(
        id: Int,
        startOffsetSeconds: TimeInterval,
        endOffsetSeconds: TimeInterval,
        durationSeconds: TimeInterval,
        distanceMeters: Double,
        meanSpeedMetersPerSecond: Double,
        meanInclinePercent: Double? = nil,
        meanHeartRateBPM: Double? = nil,
        peakHeartRateBPM: Double? = nil,
        heartRateRecovery30sBPM: Double? = nil,
        heartRateRecovery60sBPM: Double? = nil
    ) {
        self.id = id
        self.startOffsetSeconds = startOffsetSeconds
        self.endOffsetSeconds = endOffsetSeconds
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.meanSpeedMetersPerSecond = meanSpeedMetersPerSecond
        self.meanInclinePercent = meanInclinePercent
        self.meanHeartRateBPM = meanHeartRateBPM
        self.peakHeartRateBPM = peakHeartRateBPM
        self.heartRateRecovery30sBPM = heartRateRecovery30sBPM
        self.heartRateRecovery60sBPM = heartRateRecovery60sBPM
    }
}

public struct IntervalAnalysisResult: Codable, Sendable, Equatable {
    public var intervals: [DetectedInterval]
    public var baselineSpeedMetersPerSecond: Double
    public var meanHRR30sBPM: Double?
    public var meanHRR60sBPM: Double?

    public init(
        intervals: [DetectedInterval],
        baselineSpeedMetersPerSecond: Double,
        meanHRR30sBPM: Double? = nil,
        meanHRR60sBPM: Double? = nil
    ) {
        self.intervals = intervals
        self.baselineSpeedMetersPerSecond = baselineSpeedMetersPerSecond
        self.meanHRR30sBPM = meanHRR30sBPM
        self.meanHRR60sBPM = meanHRR60sBPM
    }
}

public struct LactateThresholdResult: Codable, Sendable, Equatable {
    public var thresholdSpeedMetersPerSecond: Double
    public var thresholdHeartRateBPM: Double
    public var stageCount: Int
    public var deflectionConfidence: Double
    public var methodNote: String

    public init(
        thresholdSpeedMetersPerSecond: Double,
        thresholdHeartRateBPM: Double,
        stageCount: Int,
        deflectionConfidence: Double,
        methodNote: String
    ) {
        self.thresholdSpeedMetersPerSecond = thresholdSpeedMetersPerSecond
        self.thresholdHeartRateBPM = thresholdHeartRateBPM
        self.stageCount = stageCount
        self.deflectionConfidence = deflectionConfidence
        self.methodNote = methodNote
    }
}

public struct DeviceAgreementPoint: Codable, Sendable, Equatable, Identifiable {
    public var sessionID: UUID
    public var date: Date
    public var meanSpeedMetersPerSecond: Double
    public var watchDistanceMeters: Double
    public var treadmillDistanceMeters: Double
    public var treadmillProvenance: MeasurementProvenance
    /// 100 * (Watch - Treadmill) / Treadmill
    public var signedDisagreementPercent: Double
    public var absoluteDisagreementPercent: Double

    public var id: UUID { sessionID }

    public init(
        sessionID: UUID,
        date: Date,
        meanSpeedMetersPerSecond: Double,
        watchDistanceMeters: Double,
        treadmillDistanceMeters: Double,
        treadmillProvenance: MeasurementProvenance,
        signedDisagreementPercent: Double,
        absoluteDisagreementPercent: Double
    ) {
        self.sessionID = sessionID
        self.date = date
        self.meanSpeedMetersPerSecond = meanSpeedMetersPerSecond
        self.watchDistanceMeters = watchDistanceMeters
        self.treadmillDistanceMeters = treadmillDistanceMeters
        self.treadmillProvenance = treadmillProvenance
        self.signedDisagreementPercent = signedDisagreementPercent
        self.absoluteDisagreementPercent = absoluteDisagreementPercent
    }
}

public struct SpeedBandAgreement: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var sampleCount: Int
    public var meanSignedPercent: Double
    public var meanAbsolutePercent: Double

    public init(
        id: String,
        label: String,
        sampleCount: Int,
        meanSignedPercent: Double,
        meanAbsolutePercent: Double
    ) {
        self.id = id
        self.label = label
        self.sampleCount = sampleCount
        self.meanSignedPercent = meanSignedPercent
        self.meanAbsolutePercent = meanAbsolutePercent
    }
}

public struct DeviceAgreementSummary: Codable, Sendable, Equatable {
    public var points: [DeviceAgreementPoint]
    public var meanSignedPercent: Double
    public var meanAbsolutePercent: Double
    public var standardDeviationPercent: Double
    public var lowerLimitOfAgreementPercent: Double
    public var upperLimitOfAgreementPercent: Double
    public var speedBands: [SpeedBandAgreement]

    public init(
        points: [DeviceAgreementPoint],
        meanSignedPercent: Double,
        meanAbsolutePercent: Double,
        standardDeviationPercent: Double,
        lowerLimitOfAgreementPercent: Double,
        upperLimitOfAgreementPercent: Double,
        speedBands: [SpeedBandAgreement]
    ) {
        self.points = points
        self.meanSignedPercent = meanSignedPercent
        self.meanAbsolutePercent = meanAbsolutePercent
        self.standardDeviationPercent = standardDeviationPercent
        self.lowerLimitOfAgreementPercent = lowerLimitOfAgreementPercent
        self.upperLimitOfAgreementPercent = upperLimitOfAgreementPercent
        self.speedBands = speedBands
    }
}

public enum PersonalRecordCategory: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case fastestMile = "fastest_mile"
    case fastest5K = "fastest_5k"
    case fastest10K = "fastest_10k"
    case fastestFlatEquivalent5K = "fastest_flat_5k"
    case highestSpeed10Min = "highest_speed_10min"
    case longestDistance = "longest_distance"
    case greatestElevationGain = "greatest_elevation"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fastestMile: "Fastest Indoor Mile"
        case .fastest5K: "Fastest Indoor 5K"
        case .fastest10K: "Fastest Indoor 10K"
        case .fastestFlatEquivalent5K: "Fastest Flat-Equiv. 5K"
        case .highestSpeed10Min: "Fastest 10-Min Sustained"
        case .longestDistance: "Longest Indoor Run"
        case .greatestElevationGain: "Greatest Equiv. Climb"
        }
    }
}

public struct PersonalRecord: Codable, Sendable, Equatable, Identifiable {
    public var category: PersonalRecordCategory
    public var value: Double
    public var unitLabel: String
    public var formattedPrimary: String
    public var sessionID: UUID
    public var date: Date
    public var provenance: MeasurementProvenance

    public var id: PersonalRecordCategory { category }

    public init(
        category: PersonalRecordCategory,
        value: Double,
        unitLabel: String,
        formattedPrimary: String,
        sessionID: UUID,
        date: Date,
        provenance: MeasurementProvenance
    ) {
        self.category = category
        self.value = value
        self.unitLabel = unitLabel
        self.formattedPrimary = formattedPrimary
        self.sessionID = sessionID
        self.date = date
        self.provenance = provenance
    }
}

public struct WeeklyVolumeBucket: Codable, Sendable, Equatable, Identifiable {
    public var weekStart: Date
    public var distanceMeters: Double
    public var elevationGainMeters: Double
    public var runCount: Int

    public var id: Date { weekStart }

    public init(weekStart: Date, distanceMeters: Double, elevationGainMeters: Double, runCount: Int) {
        self.weekStart = weekStart
        self.distanceMeters = distanceMeters
        self.elevationGainMeters = elevationGainMeters
        self.runCount = runCount
    }
}

public struct RunningStatsSummary: Codable, Sendable, Equatable {
    public var totalRuns: Int
    public var matchedRuns: Int
    public var totalDistanceMeters: Double
    public var totalActiveDurationSeconds: TimeInterval
    public var totalEquivalentElevationGainMeters: Double
    public var last7DaysDistanceMeters: Double
    public var last30DaysDistanceMeters: Double
    public var weeklyBuckets: [WeeklyVolumeBucket]
    public var personalRecords: [PersonalRecord]

    public init(
        totalRuns: Int = 0,
        matchedRuns: Int = 0,
        totalDistanceMeters: Double = 0,
        totalActiveDurationSeconds: TimeInterval = 0,
        totalEquivalentElevationGainMeters: Double = 0,
        last7DaysDistanceMeters: Double = 0,
        last30DaysDistanceMeters: Double = 0,
        weeklyBuckets: [WeeklyVolumeBucket] = [],
        personalRecords: [PersonalRecord] = []
    ) {
        self.totalRuns = totalRuns
        self.matchedRuns = matchedRuns
        self.totalDistanceMeters = totalDistanceMeters
        self.totalActiveDurationSeconds = totalActiveDurationSeconds
        self.totalEquivalentElevationGainMeters = totalEquivalentElevationGainMeters
        self.last7DaysDistanceMeters = last7DaysDistanceMeters
        self.last30DaysDistanceMeters = last30DaysDistanceMeters
        self.weeklyBuckets = weeklyBuckets
        self.personalRecords = personalRecords
    }
}

public struct WorkoutAnalysisSnapshot: Codable, Sendable, Equatable {
    public var sessionID: UUID
    public var averageHeartRateBPM: Double?
    public var peakHeartRateBPM: Double?
    public var averageSpeedMetersPerSecond: Double?
    public var averageInclinePercent: Double?
    public var heartRateCoverageRatio: Double
    public var synchronizedTrace: [SynchronizedTracePoint]
    public var flatEquivalent: MetricAvailability<FlatEquivalentResult>
    public var vo2Max: MetricAvailability<VO2MaxEstimate>
    public var cardiacDrift: MetricAvailability<CardiacDriftResult>
    public var efficiency: MetricAvailability<EfficiencyResult>
    public var biomechanics: MetricAvailability<BiomechanicsResult>
    public var intervals: MetricAvailability<IntervalAnalysisResult>
    public var lactateThreshold: MetricAvailability<LactateThresholdResult>
    public var deviceAgreement: MetricAvailability<DeviceAgreementPoint>

    public init(
        sessionID: UUID,
        averageHeartRateBPM: Double? = nil,
        peakHeartRateBPM: Double? = nil,
        averageSpeedMetersPerSecond: Double? = nil,
        averageInclinePercent: Double? = nil,
        heartRateCoverageRatio: Double = 0,
        synchronizedTrace: [SynchronizedTracePoint] = [],
        flatEquivalent: MetricAvailability<FlatEquivalentResult>,
        vo2Max: MetricAvailability<VO2MaxEstimate>,
        cardiacDrift: MetricAvailability<CardiacDriftResult>,
        efficiency: MetricAvailability<EfficiencyResult>,
        biomechanics: MetricAvailability<BiomechanicsResult>,
        intervals: MetricAvailability<IntervalAnalysisResult>,
        lactateThreshold: MetricAvailability<LactateThresholdResult>,
        deviceAgreement: MetricAvailability<DeviceAgreementPoint>
    ) {
        self.sessionID = sessionID
        self.averageHeartRateBPM = averageHeartRateBPM
        self.peakHeartRateBPM = peakHeartRateBPM
        self.averageSpeedMetersPerSecond = averageSpeedMetersPerSecond
        self.averageInclinePercent = averageInclinePercent
        self.heartRateCoverageRatio = heartRateCoverageRatio
        self.synchronizedTrace = synchronizedTrace
        self.flatEquivalent = flatEquivalent
        self.vo2Max = vo2Max
        self.cardiacDrift = cardiacDrift
        self.efficiency = efficiency
        self.biomechanics = biomechanics
        self.intervals = intervals
        self.lactateThreshold = lactateThreshold
        self.deviceAgreement = deviceAgreement
    }
}
