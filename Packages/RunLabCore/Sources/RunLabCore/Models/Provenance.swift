import Foundation

public enum MeasurementProvenance: String, Codable, Sendable, CaseIterable, Hashable {
    case watchMeasured = "watch_measured"
    case treadmillMeasured = "treadmill_measured"
    case manualInput = "manual_input"
    case derived = "derived"
    case experimentalEstimate = "experimental_estimate"

    public var displayName: String {
        switch self {
        case .watchMeasured: "Watch Measured"
        case .treadmillMeasured: "Treadmill Measured"
        case .manualInput: "Manual Input"
        case .derived: "Derived"
        case .experimentalEstimate: "Experimental"
        }
    }

    public var shortBadge: String {
        switch self {
        case .watchMeasured: "Watch"
        case .treadmillMeasured: "Treadmill"
        case .manualInput: "Manual"
        case .derived: "Derived"
        case .experimentalEstimate: "Experimental"
        }
    }
}

public enum QualityFlag: String, Codable, Sendable, CaseIterable, Hashable {
    case good = "good"
    case partial = "partial"
    case interpolated = "interpolated"
    case stale = "stale"
    case paused
    case gap = "gap"
    case ambiguous = "ambiguous"
    case insufficientData = "insufficient_data"
    case exploratoryTeen = "exploratory_teen"
    case syntheticDemo = "synthetic_demo"

    public var displayLabel: String {
        switch self {
        case .good: "Good"
        case .partial: "Partial Coverage"
        case .interpolated: "Interpolated"
        case .stale: "Stale Signal"
        case .paused: "Paused"
        case .gap: "Signal Gap"
        case .ambiguous: "Ambiguous"
        case .insufficientData: "Insufficient Data"
        case .exploratoryTeen: "Exploratory (<18)"
        case .syntheticDemo: "Synthetic Demo"
        }
    }
}

public enum MethodVersion {
    public static let acsmRunning = "acsm_running_v1"
    public static let vo2SubmaxLinear = "vo2_submax_acsm_tanaka_v1"
    public static let flatEquivalentMinetti = "flat_equiv_minetti_2002_v1"
    public static let racePredictionRiegelEffort = "race_pred_riegel_effort_v1"
    public static let cardiacDriftHalfMedian = "cardiac_drift_30s_median_v1"
    public static let efficiencyMetersPerBeat = "efficiency_m_per_beat_v1"
    public static let biomechanicsSingleSource = "biomech_single_source_v1"
    public static let intervalHysteresis = "interval_hysteresis_hrr_v1"
    public static let lactateThresholdDeflection = "lt_hr_deflection_exp_v1"
    public static let deviceAgreementBlandAltman = "agreement_bland_altman_v1"
    public static let ftmsParser = "ftms_0x2acd_v1"
    public static let csvExportSchema = "runlab_csv_v1"
}

public enum MetricAvailability<Value: Sendable & Codable & Equatable>: Sendable, Codable, Equatable {
    case available(
        value: Value,
        provenance: MeasurementProvenance,
        quality: QualityFlag,
        methodVersion: String,
        note: String? = nil
    )
    case unavailable(
        reason: String,
        guidance: String?,
        methodVersion: String
    )

    public var value: Value? {
        if case .available(let value, _, _, _, _) = self { return value }
        return nil
    }

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var provenance: MeasurementProvenance? {
        if case .available(_, let provenance, _, _, _) = self { return provenance }
        return nil
    }

    public var quality: QualityFlag? {
        if case .available(_, _, let quality, _, _) = self { return quality }
        return nil
    }

    public var unavailableReason: String? {
        if case .unavailable(let reason, _, _) = self { return reason }
        return nil
    }
}
