import Foundation
import Testing
import RunLabCore

struct FTMSParserTests {
    private let full = Data([
        0xfe, 0x1f, 0x38, 4, 0xd0, 2, 0x56, 0x34, 0x12, 0xe7, 0xff, 15, 0,
        123, 0, 45, 0, 2, 3, 44, 1, 88, 2, 10, 150, 95, 60, 0, 0x10, 1, 0x9c, 0xff, 44, 1
    ])

    @Test func allFields() throws {
        let p = try FTMSParser.parseTreadmillData(full)
        #expect(!p.moreData)
        #expect(p.speedMetersPerSecond == 3)
        #expect(p.averageSpeedMetersPerSecond == 2)
        #expect(p.totalDistanceMeters == 0x123456)
        #expect(p.inclinePercent == -2.5)
        #expect(p.rampAngleDegrees == 1.5)
        #expect(p.positiveElevationGainMeters == 12.3)
        #expect(p.negativeElevationGainMeters == 4.5)
        #expect(p.instantaneousPaceKilometersPerMinute == 0.2)
        #expect(p.averagePaceKilometersPerMinute == 0.3)
        #expect(p.totalEnergyKcal == 300)
        #expect(p.energyPerHourKcal == 600)
        #expect(p.energyPerMinuteKcal == 10)
        #expect(p.heartRateBPM == 150)
        #expect(p.metabolicEquivalent == 9.5)
        #expect(p.elapsedSeconds == 60)
        #expect(p.remainingSeconds == 272)
        #expect(p.forceOnBeltNewtons == -100)
        #expect(p.powerWatts == 300)
        #expect(p.warnings.isEmpty)
        #expect(p.summary.contains("-2.5%"))
        #expect(FTMSParser.hexString(for: full.prefix(3)) == "FE 1F 38")
    }

    @Test func features() throws {
        let bytes = Data([12, 16, 0, 128, 255, 0, 1, 2])
        let flags = try FTMSParser.parseFeatureFlags(bytes + Data([0]))
        #expect(flags.rawMachineFeatures == 0x8000100c)
        #expect(flags.rawTargetSettingFeatures == 0x020100ff)
        #expect(FTMSSyntheticFixtures.encodeFeatureFlags(flags) == bytes)
        for n in 0..<8 {
            #expect(throws: FTMSParseError.tooShort) { try FTMSParser.parseFeatureFlags(bytes.prefix(n)) }
        }
    }

    @Test func truncated() {
        for n in 0..<full.count {
            #expect(throws: FTMSParseError.self) { try FTMSParser.parseTreadmillData(full.prefix(n)) }
        }
        #expect(throws: FTMSParseError.truncatedField(fieldName: "Total distance", expectedBytes: 3, availableBytes: 2)) {
            try FTMSParser.parseTreadmillData(Data([5, 0, 1, 2]))
        }
        #expect(throws: FTMSParseError.tooShort) { try FTMSParser.parseTreadmillData(Data()) }
    }

    @Test func unavailable() throws {
        let p = try FTMSParser.parseTreadmillData(Data([
            0x89, 0x10, 255, 127, 255, 127, 255, 255, 255, 255, 255, 255, 127, 255, 127
        ]))
        #expect(p.moreData)
        #expect(p.speedMetersPerSecond == nil)
        #expect(p.inclinePercent == nil)
        #expect(p.rampAngleDegrees == nil)
        #expect(p.totalEnergyKcal == nil)
        #expect(p.energyPerHourKcal == nil)
        #expect(p.energyPerMinuteKcal == nil)
        #expect(p.forceOnBeltNewtons == nil)
        #expect(p.powerWatts == nil)
    }

    @Test func widePace() throws {
        let p = try FTMSParser.parseTreadmillData(Data([97, 5, 1, 1, 2, 1, 140, 1, 2]))
        #expect(p.instantaneousPaceKilometersPerMinute == 25.7)
        #expect(p.averagePaceKilometersPerMinute == 25.8)
        #expect(p.heartRateBPM == 140)
        #expect(p.elapsedSeconds == 513)
        #expect(!p.warnings.isEmpty)
        let single = try FTMSParser.parseTreadmillData(Data([65, 0, 3, 1]))
        #expect(single.averagePaceKilometersPerMinute == 25.9)
        #expect(!single.warnings.isEmpty)
    }

    private func record(_ frames: [(Double, Data)]) throws -> TreadmillSessionRecord {
        var assembler = FTMSSessionAssembler()
        for (time, bytes) in frames {
            let p = try FTMSParser.parseTreadmillData(bytes)
            assembler.consume(p, receivedAt: Date(timeIntervalSince1970: time), monotonicSeconds: time)
        }
        return assembler.finalize(machineLabel: "Test", featureFlags: nil, captureMode: .syntheticDemo)
    }

    @Test func splitAndIsolation() throws {
        let speed = Data([0, 0, 104, 1])
        let extra = Data([13, 0, 1, 0, 1, 15, 0, 255, 127])
        let result = try record([(0, extra), (0.4, speed), (1, speed), (1.41, extra)])
        #expect(result.samples.count == 3)
        #expect(result.samples.first?.speedMetersPerSecond == 1)
        #expect(result.samples.first?.inclinePercent == 1.5)
        #expect(result.samples.first?.cumulativeDistanceMeters == 65537)
        #expect(result.samples.dropFirst().first?.inclinePercent == nil)
        #expect(result.samples.last?.speedMetersPerSecond == nil)
    }

    @Test func trapezoidsAndGaps() throws {
        let slow = Data([0, 0, 104, 1])
        let fast = Data([0, 0, 56, 4])
        let result = try record([(0, slow), (5, fast), (11, fast), (12, slow)])
        #expect(result.samples.compactMap(\.cumulativeDistanceMeters) == [0, 10, 10, 12])
        #expect(result.samples.allSatisfy { $0.distanceProvenance == .derived && $0.inclinePercent == nil })
        #expect(result.totalDistanceProvenance == .derived)
        #expect(result.interruptionIntervals.map(\.duration) == [6])
        #expect(result.samples.dropFirst(2).first?.qualityFlag == .gap)
    }

    @Test func counterJitterAndResets() throws {
        let result = try record([100, 95, 96, 2, 12, 0].enumerated().map {
            (Double($0.offset), Data([4, 0, 104, 1, UInt8($0.element), 0, 0]))
        })
        #expect(result.samples.compactMap(\.cumulativeDistanceMeters) == [100, 100, 100, 102, 112, 112])
        #expect(result.counterResetTimestamps.map(\.timeIntervalSince1970) == [3, 5])
        #expect(result.parserWarnings.count == 2)
        #expect(result.totalDistanceProvenance == .treadmillMeasured)
    }

    @Test(arguments: FTMSReplayScenario.allCases)
    func replay(_ scenario: FTMSReplayScenario) async throws {
        let client = FTMSReplayClient(scenario: scenario, playbackInterval: 0)
        let events = client.events()
        await client.startScanning()
        var samples: [TreadmillSample] = []
        var warnings: [String] = []
        var stale = false
        var resumed = false
        var features: TreadmillFeatureFlags?
        loop: for await event in events {
            switch event {
            case .discovered(let devices):
                let device = try #require(devices.first)
                await client.connect(to: device.id)
            case .sampleReceived(let sample): samples.append(sample)
            case .featureFlagsRead(let flags): features = flags
            case .signalStale: stale = true
            case .signalResumed: resumed = true
            case .diagnosticPacket(let packet):
                if let warning = packet.warning { warnings.append(warning) }
            case .stateChanged(.disconnected): break loop
            default: break
            }
        }
        let session = await client.sessionRecord()
        #expect(features != nil)
        #expect(session.samples == samples)
        #expect(session.captureMode == .syntheticDemo)
        #expect(!samples.isEmpty)
        switch scenario {
        case .steadyFlat5K:
            #expect(session.totalDistanceMeters == 5000)
            #expect(samples.allSatisfy { $0.inclinePercent == 0 })
        case .rollingHills:
            #expect(Set(samples.compactMap(\.inclinePercent)).count > 5)
        case .splitPacketsBowFlexStyle:
            #expect(samples.count == 61)
            #expect(samples.allSatisfy { $0.speedMetersPerSecond == 2.5 && $0.inclinePercent == 2 })
            #expect(session.totalDistanceMeters == 150)
        case .missingInclineAndSpeedOnly:
            #expect(!session.hasInclineTelemetry)
            #expect(session.totalDistanceMeters == 150)
            #expect(session.totalDistanceProvenance == .derived)
        case .dropoutAndCounterReset:
            #expect(stale && resumed)
            #expect(session.interruptionIntervals.map(\.duration) == [12])
            #expect(session.counterResetTimestamps.count == 1)
            #expect(session.totalDistanceMeters == 120)
        case .corruptedAndTruncatedFrames:
            #expect(warnings.count == 15)
            #expect(Set(session.parserWarnings) == Set(warnings))
            #expect(session.parserWarnings.count == Set(warnings).count)
            #expect(samples.count == 46)
            #expect(samples.contains { $0.inclinePercent == nil })
        }
    }
}
