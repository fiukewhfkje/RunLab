import Foundation

public enum FTMSConstants {
    public static let serviceUUID = "1826"
    public static let featureUUID = "2ACC"
    public static let treadmillDataUUID = "2ACD"
}

public enum FTMSParseError: Error, Sendable, Equatable {
    case tooShort
    case truncatedField(fieldName: String, expectedBytes: Int, availableBytes: Int)
}

public struct FTMSParsedPacket: Sendable, Equatable {
    public let flags: UInt16
    public var moreData: Bool { flags & 1 != 0 }
    public var speedMetersPerSecond: Double?
    public var averageSpeedMetersPerSecond: Double?
    public var totalDistanceMeters: Double?
    public var inclinePercent: Double?
    public var rampAngleDegrees: Double?
    public var positiveElevationGainMeters: Double?
    public var negativeElevationGainMeters: Double?
    public var instantaneousPaceKilometersPerMinute: Double?
    public var averagePaceKilometersPerMinute: Double?
    public var totalEnergyKcal: Double?
    public var energyPerHourKcal: Double?
    public var energyPerMinuteKcal: Double?
    public var heartRateBPM: Double?
    public var metabolicEquivalent: Double?
    public var elapsedSeconds: TimeInterval?
    public var remainingSeconds: TimeInterval?
    public var forceOnBeltNewtons: Double?
    public var powerWatts: Double?
    public var warnings: [String] = []

    public var summary: String {
        var parts = [String(format: "Flags %04X", flags)]
        if moreData { parts.append("Continuation") }
        if let speedMetersPerSecond { parts.append(String(format: "%.2f m/s", speedMetersPerSecond)) }
        if let totalDistanceMeters { parts.append("\(Int(totalDistanceMeters)) m") }
        if let inclinePercent { parts.append("\(inclinePercent)% grade") }
        if let elapsedSeconds { parts.append("\(Int(elapsedSeconds)) s") }
        if let heartRateBPM { parts.append("\(Int(heartRateBPM)) bpm") }
        if let powerWatts { parts.append("\(powerWatts) W") }
        return parts.joined(separator: " · ")
    }
}

public enum FTMSParser: Sendable {
    private struct Reader {
        var data: Data

        mutating func read(_ field: String, _ width: Int = 2) throws -> UInt32 {
            guard data.count >= width else {
                throw FTMSParseError.truncatedField(fieldName: field, expectedBytes: width, availableBytes: data.count)
            }
            var result: UInt32 = 0
            for index in 0..<width {
                result |= UInt32(data.removeFirst()) << (8 * index)
            }
            return result
        }

        mutating func signed(_ field: String, scale: Double = 1) throws -> Double? {
            let value = Int16(bitPattern: UInt16(try read(field)))
            return value == .max ? nil : Double(value) / scale
        }

        mutating func energy(_ field: String, width: Int = 2) throws -> Double? {
            let value = try read(field, width)
            return value == (width == 1 ? 0xff : 0xffff) ? nil : Double(value)
        }
    }

    public static func parseFeatureFlags(_ data: Data) throws -> TreadmillFeatureFlags {
        guard data.count >= 8 else { throw FTMSParseError.tooShort }
        var reader = Reader(data: data)
        return try TreadmillFeatureFlags(
            rawMachineFeatures: reader.read("Machine features", 4),
            rawTargetSettingFeatures: reader.read("Target features", 4)
        )
    }

    public static func parseTreadmillData(_ data: Data) throws -> FTMSParsedPacket {
        guard data.count >= 2 else { throw FTMSParseError.tooShort }
        var reader = Reader(data: data)
        let flags = UInt16(try reader.read("Flags"))
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        var packet = FTMSParsedPacket(flags: flags)
        if !packet.moreData {
            packet.speedMetersPerSecond = Double(try reader.read("Instantaneous speed")) / 360
        }
        if has(1) { packet.averageSpeedMetersPerSecond = Double(try reader.read("Average speed")) / 360 }
        if has(2) { packet.totalDistanceMeters = Double(try reader.read("Total distance", 3)) }
        if has(3) {
            packet.inclinePercent = try reader.signed("Inclination", scale: 10)
            packet.rampAngleDegrees = try reader.signed("Ramp angle", scale: 10)
        }
        if has(4) {
            packet.positiveElevationGainMeters = Double(try reader.read("Positive gain")) / 10
            packet.negativeElevationGainMeters = Double(try reader.read("Negative gain")) / 10
        }
        let paceCount = (flags & 0x60).nonzeroBitCount
        let suffixBytes = [5, 1, 1, 2, 2, 4].enumerated().reduce(0) {
            $0 + (has(7 + $1.offset) ? $1.element : 0)
        }
        let wide = paceCount > 0 && flags & 0xe000 == 0 && reader.data.count == suffixBytes + paceCount * 2
        if wide { packet.warnings.append("Decoded 16-bit pace from packet length.") }
        if has(5) {
            packet.instantaneousPaceKilometersPerMinute = Double(try reader.read("Instantaneous pace", wide ? 2 : 1)) / 10
        }
        if has(6) {
            packet.averagePaceKilometersPerMinute = Double(try reader.read("Average pace", wide ? 2 : 1)) / 10
        }
        if has(7) {
            packet.totalEnergyKcal = try reader.energy("Total energy")
            packet.energyPerHourKcal = try reader.energy("Energy per hour")
            packet.energyPerMinuteKcal = try reader.energy("Energy per minute", width: 1)
        }
        if has(8) { packet.heartRateBPM = Double(try reader.read("Heart rate", 1)) }
        if has(9) { packet.metabolicEquivalent = Double(try reader.read("MET", 1)) / 10 }
        if has(10) { packet.elapsedSeconds = Double(try reader.read("Elapsed time")) }
        if has(11) { packet.remainingSeconds = Double(try reader.read("Remaining time")) }
        if has(12) {
            packet.forceOnBeltNewtons = try reader.signed("Force on belt")
            packet.powerWatts = try reader.signed("Power")
        }
        if !reader.data.isEmpty { packet.warnings.append("Ignored \(reader.data.count) trailing bytes.") }
        if flags & 0xe000 != 0 { packet.warnings.append("Reserved flags set.") }
        return packet
    }

    public static func hexString(for data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
