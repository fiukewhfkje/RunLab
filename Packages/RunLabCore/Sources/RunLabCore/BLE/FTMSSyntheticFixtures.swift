import Foundation

public enum FTMSReplayScenario: String, CaseIterable, Sendable, Identifiable {
    case steadyFlat5K, rollingHills, splitPacketsBowFlexStyle, missingInclineAndSpeedOnly
    case dropoutAndCounterReset, corruptedAndTruncatedFrames

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .steadyFlat5K: "Steady flat 5K"
        case .rollingHills: "Rolling hills"
        case .splitPacketsBowFlexStyle: "Split packets"
        case .missingInclineAndSpeedOnly: "Speed only"
        case .dropoutAndCounterReset: "Dropout and counter reset"
        case .corruptedAndTruncatedFrames: "Damaged packets"
        }
    }
}

public enum FTMSSyntheticFixtures {
    public static func encodeFeatureFlags(_ flags: TreadmillFeatureFlags) -> Data {
        var data = Data()
        for value in [flags.rawMachineFeatures, flags.rawTargetSettingFeatures] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    public static func encodeTreadmillPacket(
        speedMetersPerSecond: Double? = nil, totalDistanceMeters: UInt32? = nil,
        inclinePercent: Double? = nil, elapsedSeconds: UInt16? = nil
    ) -> Data {
        var flags: UInt16 = 0
        var payload = Data()
        func append(_ value: UInt16) {
            payload.append(UInt8(truncatingIfNeeded: value))
            payload.append(UInt8(value >> 8))
        }
        if let speedMetersPerSecond {
            append(UInt16(max(0, min(65535, (speedMetersPerSecond * 360).rounded()))))
        } else {
            flags |= 1
        }
        if let totalDistanceMeters {
            flags |= 4
            append(UInt16(truncatingIfNeeded: totalDistanceMeters))
            payload.append(UInt8(truncatingIfNeeded: totalDistanceMeters >> 16))
        }
        if let inclinePercent {
            flags |= 8
            append(UInt16(bitPattern: Int16(max(-32768, min(32766, (inclinePercent * 10).rounded())))))
            append(0x7fff)
        }
        if let elapsedSeconds {
            flags |= 1 << 10
            append(elapsedSeconds)
        }
        return Data([UInt8(truncatingIfNeeded: flags), UInt8(flags >> 8)]) + payload
    }

    public static func frames(for scenario: FTMSReplayScenario) -> [(seconds: TimeInterval, data: Data)] {
        var frames: [(TimeInterval, Data)] = []
        let end = scenario == .steadyFlat5K ? 2000 : 60
        for t in 0...end {
            let seconds = Double(t)
            let distance = UInt32(seconds * 2.5)
            let elapsed = UInt16(t)
            switch scenario {
            case .splitPacketsBowFlexStyle:
                frames.append((seconds, encodeTreadmillPacket(speedMetersPerSecond: 2.5)))
                frames.append((seconds + 0.1, encodeTreadmillPacket(
                    totalDistanceMeters: distance, inclinePercent: 2, elapsedSeconds: elapsed)))
            case .missingInclineAndSpeedOnly:
                frames.append((seconds, encodeTreadmillPacket(speedMetersPerSecond: 2.5)))
            case .dropoutAndCounterReset:
                if t > 20 && t < 32 { continue }
                frames.append((seconds, encodeTreadmillPacket(
                    speedMetersPerSecond: 2.5, totalDistanceMeters: t >= 32 ? distance - 80 : distance,
                    inclinePercent: 1, elapsedSeconds: t >= 32 ? elapsed - 32 : elapsed)))
            case .corruptedAndTruncatedFrames where t % 4 == 1:
                frames.append((seconds, Data([4, 0, 132, 3, 1])))
            case .corruptedAndTruncatedFrames where t % 4 == 2:
                frames.append((seconds, Data([8, 0, 132, 3, 255, 127, 255, 127])))
            default:
                let grade = scenario == .rollingHills ? 3 + 3 * sin(seconds * .pi / 15) : 0
                frames.append((seconds, encodeTreadmillPacket(
                    speedMetersPerSecond: 2.5, totalDistanceMeters: distance,
                    inclinePercent: grade, elapsedSeconds: elapsed)))
            }
        }
        return frames
    }
}
