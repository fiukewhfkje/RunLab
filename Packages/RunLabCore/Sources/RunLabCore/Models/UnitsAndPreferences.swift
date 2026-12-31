import Foundation

public enum UnitPreference: String, Codable, Sendable, CaseIterable, Hashable {
    case imperial
    case metric

    public var distanceUnitShort: String {
        switch self {
        case .imperial: "mi"
        case .metric: "km"
        }
    }

    public var speedUnitShort: String {
        switch self {
        case .imperial: "mph"
        case .metric: "km/h"
        }
    }

    public var paceUnitShort: String {
        switch self {
        case .imperial: "/mi"
        case .metric: "/km"
        }
    }

    public var elevationUnitShort: String {
        switch self {
        case .imperial: "ft"
        case .metric: "m"
        }
    }

    public var stepLengthUnitShort: String {
        switch self {
        case .imperial: "ft"
        case .metric: "m"
        }
    }
}

public enum AppearancePreference: String, Codable, Sendable, CaseIterable, Hashable {
    case dark
    case system
    case light

    public var displayName: String {
        switch self {
        case .dark: "Dark"
        case .system: "System"
        case .light: "Light"
        }
    }
}

public struct UserPhysiologyProfile: Codable, Sendable, Equatable, Hashable {
    public var ageYears: Int?
    public var customMaxHeartRateBPM: Double?
    public var restingHeartRateBPM: Double?
    public var preferredTreadmillLabel: String?

    public init(
        ageYears: Int? = nil,
        customMaxHeartRateBPM: Double? = nil,
        restingHeartRateBPM: Double? = nil,
        preferredTreadmillLabel: String? = nil
    ) {
        self.ageYears = ageYears
        self.customMaxHeartRateBPM = customMaxHeartRateBPM
        self.restingHeartRateBPM = restingHeartRateBPM
        self.preferredTreadmillLabel = preferredTreadmillLabel
    }

    /// Returns effective HRmax and whether it came from user override vs Tanaka (208 - 0.7 * age).
    public func resolvedMaxHeartRate() -> (bpm: Double, sourceDescription: String, isTeen: Bool)? {
        let teen = (ageYears ?? 99) < 18
        if let custom = customMaxHeartRateBPM, custom >= 130, custom <= 230 {
            return (custom, "User-entered HRmax", teen)
        }
        if let age = ageYears, age >= 10, age <= 95 {
            let tanaka = 208.0 - 0.7 * Double(age)
            return (tanaka, "Tanaka estimate (208 − 0.7 × age)", teen)
        }
        return nil
    }
}

public struct AppPreferences: Codable, Sendable, Equatable, Hashable {
    public var units: UnitPreference
    public var appearance: AppearancePreference
    public var isDemoModeEnabled: Bool
    public var syncIndoorVO2ToHealth: Bool
    public var healthHistoryBackfillVersion: Int
    public var profile: UserPhysiologyProfile

    public init(
        units: UnitPreference = .imperial,
        appearance: AppearancePreference = .dark,
        isDemoModeEnabled: Bool = false,
        syncIndoorVO2ToHealth: Bool = true,
        healthHistoryBackfillVersion: Int = 0,
        profile: UserPhysiologyProfile = UserPhysiologyProfile()
    ) {
        self.units = units
        self.appearance = appearance
        self.isDemoModeEnabled = isDemoModeEnabled
        self.syncIndoorVO2ToHealth = syncIndoorVO2ToHealth
        self.healthHistoryBackfillVersion = healthHistoryBackfillVersion
        self.profile = profile
    }

    private enum CodingKeys: String, CodingKey {
        case units, appearance, isDemoModeEnabled, syncIndoorVO2ToHealth, healthHistoryBackfillVersion, profile
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        units = try c.decodeIfPresent(UnitPreference.self, forKey: .units) ?? .imperial
        appearance = try c.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? .dark
        isDemoModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .isDemoModeEnabled) ?? false
        syncIndoorVO2ToHealth = try c.decodeIfPresent(Bool.self, forKey: .syncIndoorVO2ToHealth) ?? true
        healthHistoryBackfillVersion = try c.decodeIfPresent(Int.self, forKey: .healthHistoryBackfillVersion) ?? 0
        profile = try c.decodeIfPresent(UserPhysiologyProfile.self, forKey: .profile) ?? UserPhysiologyProfile()
    }
}

public enum RunLabFormatting {
    public static let metersPerMile = 1609.344
    public static let feetPerMeter = 3.280839895

    public static func distanceValue(meters: Double, units: UnitPreference) -> Double {
        switch units {
        case .imperial: meters / metersPerMile
        case .metric: meters / 1000.0
        }
    }

    public static func speedValue(metersPerSecond: Double, units: UnitPreference) -> Double {
        switch units {
        case .imperial: metersPerSecond * 3600.0 / metersPerMile
        case .metric: metersPerSecond * 3.6
        }
    }

    public static func elevationValue(meters: Double, units: UnitPreference) -> Double {
        switch units {
        case .imperial: meters * feetPerMeter
        case .metric: meters
        }
    }

    public static func formatDistance(meters: Double, units: UnitPreference, decimals: Int = 2) -> String {
        let value = distanceValue(meters: meters, units: units)
        return String(format: "%.\(decimals)f %@", value, units.distanceUnitShort)
    }

    public static func formatSpeed(metersPerSecond: Double, units: UnitPreference, decimals: Int = 1) -> String {
        let value = speedValue(metersPerSecond: metersPerSecond, units: units)
        return String(format: "%.\(decimals)f %@", value, units.speedUnitShort)
    }

    public static func formatPace(metersPerSecond: Double, units: UnitPreference) -> String {
        guard metersPerSecond > 0.1 else { return "—" }
        let unitMeters = units == .imperial ? metersPerMile : 1000.0
        let secondsPerUnit = unitMeters / metersPerSecond
        guard secondsPerUnit.isFinite, secondsPerUnit > 0, secondsPerUnit < 3600 else { return "—" }
        let rounded = Int(secondsPerUnit.rounded())
        let mins = rounded / 60
        let secs = rounded % 60
        return String(format: "%d:%02d%@", mins, secs, units.paceUnitShort)
    }

    public static func formatWorkoutTime(_ seconds: TimeInterval) -> String {
        formatDuration(seconds: seconds.rounded(.down))
    }

    public static func formatDuration(seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    public static func formatSignedDurationDelta(seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
        let sign = seconds < 0 ? "−" : "+"
        return "\(sign)\(formatDuration(seconds: abs(seconds)))"
    }

    public static func formatElevation(meters: Double, units: UnitPreference) -> String {
        let value = elevationValue(meters: meters, units: units)
        return String(format: "%.0f %@", value, units.elevationUnitShort)
    }

    public static func formatGrade(percent: Double) -> String {
        String(format: "%.1f%%", percent)
    }
}
