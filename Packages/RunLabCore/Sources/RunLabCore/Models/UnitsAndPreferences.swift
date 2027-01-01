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
    public var isAgeManuallySet: Bool
    public var customMaxHeartRateBPM: Double?
    public var restingHeartRateBPM: Double?
    public var preferredTreadmillLabel: String?

    public init(
        ageYears: Int? = nil,
        isAgeManuallySet: Bool = false,
        customMaxHeartRateBPM: Double? = nil,
        restingHeartRateBPM: Double? = nil,
        preferredTreadmillLabel: String? = nil
    ) {
        self.ageYears = ageYears
        self.isAgeManuallySet = isAgeManuallySet
        self.customMaxHeartRateBPM = customMaxHeartRateBPM
        self.restingHeartRateBPM = restingHeartRateBPM
        self.preferredTreadmillLabel = preferredTreadmillLabel
    }

    private enum CodingKeys: String, CodingKey {
        case ageYears, isAgeManuallySet, customMaxHeartRateBPM, restingHeartRateBPM, preferredTreadmillLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ageYears = try c.decodeIfPresent(Int.self, forKey: .ageYears)
        isAgeManuallySet = try c.decodeIfPresent(Bool.self, forKey: .isAgeManuallySet) ?? false
        customMaxHeartRateBPM = try c.decodeIfPresent(Double.self, forKey: .customMaxHeartRateBPM)
        restingHeartRateBPM = try c.decodeIfPresent(Double.self, forKey: .restingHeartRateBPM)
        preferredTreadmillLabel = try c.decodeIfPresent(String.self, forKey: .preferredTreadmillLabel)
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
    public var healthHistoryBackfillVersion: Int
    public var retiredHealthAccessHint = false
    public var dismissedObservedMaxHRBPM: Int?
    public var profile: UserPhysiologyProfile

    public init(
        units: UnitPreference = .imperial,
        appearance: AppearancePreference = .dark,
        isDemoModeEnabled: Bool = false,
        healthHistoryBackfillVersion: Int = 0,
        dismissedObservedMaxHRBPM: Int? = nil,
        profile: UserPhysiologyProfile = UserPhysiologyProfile()
    ) {
        self.units = units
        self.appearance = appearance
        self.isDemoModeEnabled = isDemoModeEnabled
        self.healthHistoryBackfillVersion = healthHistoryBackfillVersion
        self.dismissedObservedMaxHRBPM = dismissedObservedMaxHRBPM
        self.profile = profile
    }

    private enum CodingKeys: String, CodingKey {
        case units, appearance, isDemoModeEnabled, healthHistoryBackfillVersion, profile, retiredHealthAccessHint, dismissedObservedMaxHRBPM
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        units = try c.decodeIfPresent(UnitPreference.self, forKey: .units) ?? .imperial
        appearance = try c.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? .dark
        isDemoModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .isDemoModeEnabled) ?? false
        retiredHealthAccessHint = try c.decodeIfPresent(Bool.self, forKey: .retiredHealthAccessHint) ?? false
        dismissedObservedMaxHRBPM = try c.decodeIfPresent(Int.self, forKey: .dismissedObservedMaxHRBPM)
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
        guard rounded > 0, rounded < 3600 else { return "—" }
        let mins = rounded / 60
        let secs = rounded % 60
        return String(format: "%d:%02d%@", mins, secs, units.paceUnitShort)
    }

    public static func parseDecimal(_ text: String, locale: Locale = .current) -> Double? {
        let bodyRaw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bodyRaw.isEmpty else { return nil }

        var body = bodyRaw
        var sign = ""
        if let first = body.first, first == "-" || first == "+" || first == "\u{2212}" {
            sign = first == "+" ? "" : "-"
            body.removeFirst()
        }
        guard !body.isEmpty else { return nil }

        func isASCIIDigit(_ ch: Character) -> Bool {
            guard let ascii = ch.asciiValue else { return false }
            return ascii >= 48 && ascii <= 57
        }

        func isValidGroupedInteger(_ s: String, separator: Character) -> Bool {
            let parts = s.split(separator: separator, omittingEmptySubsequences: false)
            guard parts.count >= 2,
                  let first = parts.first,
                  (1...3).contains(first.count),
                  first.allSatisfy(isASCIIDigit) else { return false }
            return parts.dropFirst().allSatisfy { $0.count == 3 && $0.allSatisfy(isASCIIDigit) }
        }

        let localeDecimal = locale.decimalSeparator.flatMap { $0.count == 1 ? $0.first : nil } ?? "."
        let localeGrouping = locale.groupingSeparator.flatMap { $0.count == 1 ? $0.first : nil }

        var groupingCandidates: Set<Character> = [" ", "\u{00A0}", "\u{202F}"]
        if let localeGrouping, localeGrouping != localeDecimal {
            groupingCandidates.insert(localeGrouping)
        }

        let decimalCandidates: Set<Character> = [".", ",", localeDecimal]
        let nonDigits = body.filter { !isASCIIDigit($0) }
        let uniqueNonDigits = Set(nonDigits)

        guard uniqueNonDigits.allSatisfy({ decimalCandidates.contains($0) || groupingCandidates.contains($0) }),
              body.contains(where: isASCIIDigit) else {
            return nil
        }

        let normalized: String
        if uniqueNonDigits.isEmpty {
            normalized = body
        } else if uniqueNonDigits.count == 1, let sep = uniqueNonDigits.first {
            if nonDigits.count == 1 {
                if sep == "." || sep == "," || sep == localeDecimal {
                    if sep == localeGrouping, sep != localeDecimal, isValidGroupedInteger(body, separator: sep) {
                        normalized = body.filter { $0 != sep }
                    } else {
                        normalized = body.map { $0 == sep ? "." : String($0) }.joined()
                    }
                } else if groupingCandidates.contains(sep), isValidGroupedInteger(body, separator: sep) {
                    normalized = body.filter { $0 != sep }
                } else {
                    return nil
                }
            } else if groupingCandidates.contains(sep), isValidGroupedInteger(body, separator: sep) {
                normalized = body.filter { $0 != sep }
            } else {
                return nil
            }
        } else {
            guard let lastSepIndex = body.lastIndex(where: { !isASCIIDigit($0) }) else {
                return nil
            }
            let lastSep = body[lastSepIndex]
            guard decimalCandidates.contains(lastSep) else { return nil }
            let intPart = String(body[..<lastSepIndex])
            let fracPart = String(body[body.index(after: lastSepIndex)...])
            guard fracPart.allSatisfy(isASCIIDigit) else { return nil }
            let intSeparators = Set(intPart.filter { !isASCIIDigit($0) })
            guard intSeparators.count == 1,
                  let groupSep = intSeparators.first,
                  groupSep != lastSep,
                  isValidGroupedInteger(intPart, separator: groupSep),
                  groupingCandidates.contains(groupSep) || ((groupSep == "," || groupSep == ".") && (lastSep == "," || lastSep == ".")) else {
                return nil
            }
            let cleanInt = intPart.filter { $0 != groupSep }
            normalized = fracPart.isEmpty ? cleanInt : "\(cleanInt).\(fracPart)"
        }

        guard let value = Double(sign + normalized), value.isFinite else { return nil }
        return value
    }

    public static func splitTimes(_ durations: [TimeInterval]) -> [String] {
        var seconds = durations.map { $0.rounded(.down) }
        let remainder = durations.reduce(0, +).rounded(.down) - seconds.reduce(0, +)
        if remainder > 0, remainder <= Double(seconds.count) {
            let order = durations.indices.sorted {
                durations[$0] - seconds[$0] > durations[$1] - seconds[$1]
            }
            for index in order.prefix(Int(remainder)) { seconds[index] += 1 }
        }
        return seconds.map { formatDuration(seconds: $0) }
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
