import Foundation

public struct FTMSSessionAssembler: Sendable {
    public static let mergeWindow: TimeInterval = 0.4
    public let staleThresholdSeconds: TimeInterval
    public private(set) var samples: [TreadmillSample] = []
    public private(set) var interruptionIntervals: [TimeIntervalWindow] = []
    public private(set) var counterResetTimestamps: [Date] = []
    public private(set) var parserWarnings: [String] = []
    private var pending: TreadmillSample?
    private var pendingFields: UInt16 = 0
    private var origin: TimeInterval?
    private var lastTime: TimeInterval?
    public private(set) var lastDate: Date?
    private var possibleReset: (index: Int, distance: Double)?
    private var previousCounter: Double?
    private var offset = 0.0
    private var measured: Double?
    private var derived: Double?
    private var disconnectedSinceLastPacket = false

    private mutating func warn(_ message: String) {
        if !parserWarnings.contains(message) { parserWarnings.append(message) }
    }

    public init(staleThresholdSeconds: TimeInterval = 5) {
        self.staleThresholdSeconds = staleThresholdSeconds
    }

    @discardableResult
    public mutating func markDisconnected() -> TreadmillSample? {
        let completed = flush()
        if lastDate != nil {
            disconnectedSinceLastPacket = true
        }
        return completed
    }

    @discardableResult
    public mutating func consume(
        _ packet: FTMSParsedPacket, receivedAt: Date, monotonicSeconds: TimeInterval
    ) -> TreadmillSample? {
        guard monotonicSeconds.isFinite, monotonicSeconds >= (lastTime ?? monotonicSeconds) else {
            warn(monotonicSeconds.isFinite ? "Ignored out-of-order timestamp." : "Ignored nonfinite timestamp (\(monotonicSeconds)).")
            return nil
        }
        if origin == nil { origin = monotonicSeconds }
        let elapsed = monotonicSeconds - (origin ?? monotonicSeconds)
        let gap = disconnectedSinceLastPacket || monotonicSeconds - (lastTime ?? monotonicSeconds) > staleThresholdSeconds
        let fields = (packet.flags ^ 1) & 0x1fff
        let merge = !gap && pendingFields & fields == 0 &&
            elapsed <= (pending?.elapsedMonotonicSeconds ?? elapsed) + Self.mergeWindow
        let completed = merge ? nil : flush()
        disconnectedSinceLastPacket = false
        if gap, let lastDate {
            interruptionIntervals.append(.init(start: lastDate, end: receivedAt))
        }
        lastDate = receivedAt
        lastTime = monotonicSeconds
        for warning in packet.warnings { warn(warning) }
        var sample = pending ?? TreadmillSample(
            timestamp: receivedAt, elapsedMonotonicSeconds: elapsed, qualityFlag: gap ? .gap : .good
        )
        sample.speedMetersPerSecond = packet.speedMetersPerSecond ?? sample.speedMetersPerSecond
        sample.averageSpeedMetersPerSecond = packet.averageSpeedMetersPerSecond ?? sample.averageSpeedMetersPerSecond
        sample.cumulativeDistanceMeters = packet.totalDistanceMeters ?? sample.cumulativeDistanceMeters
        sample.inclinePercent = packet.inclinePercent ?? sample.inclinePercent
        sample.rampAngleDegrees = packet.rampAngleDegrees ?? sample.rampAngleDegrees
        sample.positiveElevationGainMeters = packet.positiveElevationGainMeters ?? sample.positiveElevationGainMeters
        sample.negativeElevationGainMeters = packet.negativeElevationGainMeters ?? sample.negativeElevationGainMeters
        sample.treadmillHeartRateBPM = packet.heartRateBPM ?? sample.treadmillHeartRateBPM
        sample.elapsedTreadmillSeconds = packet.elapsedSeconds ?? sample.elapsedTreadmillSeconds
        sample.powerWatts = packet.powerWatts ?? sample.powerWatts
        pendingFields |= fields
        pending = sample
        return completed
    }

    @discardableResult
    public mutating func flush() -> TreadmillSample? {
        guard var sample = pending else { return nil }
        pending = nil
        pendingFields = 0
        if let counter = sample.cumulativeDistanceMeters {
            if let previousCounter, previousCounter - counter > 5 {
                if previousCounter > 20 && possibleReset == nil {
                    possibleReset = (samples.count, counter)
                } else {
                    offset = measured ?? 0
                    let first = possibleReset.map { samples[$0.index] } ?? sample
                    if let reset = possibleReset {
                        measured = offset + reset.distance
                        samples[reset.index].cumulativeDistanceMeters = measured
                    }
                    counterResetTimestamps.append(first.timestamp)
                    warn("Distance counter reset at \(first.elapsedMonotonicSeconds) s.")
                    possibleReset = nil
                }
            } else {
                possibleReset = nil
            }
            if possibleReset == nil {
                previousCounter = counter
                measured = max(measured ?? 0, offset + counter)
            }
            sample.cumulativeDistanceMeters = measured
        } else if measured == nil, let speed = sample.speedMetersPerSecond {
            var distance = derived ?? 0
            if let last = samples.last, let prior = last.speedMetersPerSecond, sample.qualityFlag != .gap {
                let dt = sample.elapsedMonotonicSeconds - last.elapsedMonotonicSeconds
                if dt <= staleThresholdSeconds { distance += dt * (prior + speed) / 2 }
            }
            derived = distance
            sample.cumulativeDistanceMeters = distance
            sample.distanceProvenance = .derived
        }
        if sample.speedMetersPerSecond == nil && sample.qualityFlag == .good { sample.qualityFlag = .partial }
        samples.append(sample)
        return sample
    }

    public mutating func finalize(
        machineLabel: String, featureFlags: TreadmillFeatureFlags?, captureMode: TreadmillCaptureMode
    ) -> TreadmillSessionRecord {
        flush()
        let start = samples.first?.timestamp ?? Date()
        return TreadmillSessionRecord(
            startDate: start, endDate: lastDate ?? start, captureMode: captureMode,
            machineLabel: machineLabel, featureFlags: featureFlags, samples: samples,
            interruptionIntervals: interruptionIntervals, counterResetTimestamps: counterResetTimestamps,
            totalDistanceMeters: measured ?? derived,
            totalDistanceProvenance: measured == nil ? .derived : .treadmillMeasured,
            parserWarnings: parserWarnings
        )
    }

    public mutating func receive(
        _ data: Data, characteristicUUID: String, receivedAt: Date, monotonicSeconds: TimeInterval
    ) -> [BLEClientEvent] {
        var events: [BLEClientEvent] = []
        var diagnostic = BLEDiagnosticPacket(
            receivedAt: receivedAt, characteristicUUID: characteristicUUID,
            rawHex: FTMSParser.hexString(for: data), summary: "Invalid FTMS packet"
        )
        do {
            switch characteristicUUID {
            case FTMSConstants.featureUUID:
                let flags = try FTMSParser.parseFeatureFlags(data)
                diagnostic.summary = String(format: "Machine %08X · Targets %08X",
                                            flags.rawMachineFeatures, flags.rawTargetSettingFeatures)
                events.append(.featureFlagsRead(flags))
            case FTMSConstants.treadmillDataUUID:
                let packet = try FTMSParser.parseTreadmillData(data)
                diagnostic.summary = packet.summary
                if !packet.warnings.isEmpty { diagnostic.warning = packet.warnings.joined(separator: " ") }
                if let sample = consume(packet, receivedAt: receivedAt, monotonicSeconds: monotonicSeconds) {
                    events.append(.sampleReceived(sample))
                }
            default: return []
            }
        } catch {
            diagnostic.warning = String(describing: error)
            warn(String(describing: error))
        }
        events.append(.diagnosticPacket(diagnostic))
        return events
    }
}
