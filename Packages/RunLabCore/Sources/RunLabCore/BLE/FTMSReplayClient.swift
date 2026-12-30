import Foundation

public actor FTMSReplayClient: TreadmillBLEClientProtocol {
    private let scenario: FTMSReplayScenario
    private let playbackInterval: TimeInterval
    private nonisolated let channel = AsyncStream<BLEClientEvent>.makeStream()
    public nonisolated let deviceID = UUID()
    private var playback: Task<Void, Never>?
    private var dropoutBegan: Date?
    private var assembler = FTMSSessionAssembler()
    private var label: String { "Demo · " + scenario.displayName }
    private var features: TreadmillFeatureFlags {
        .init(rawMachineFeatures: scenario == .missingInclineAndSpeedOnly ? 0 : 0x100c)
    }

    public init(scenario: FTMSReplayScenario, playbackInterval: TimeInterval = 1) {
        self.scenario = scenario
        self.playbackInterval = playbackInterval.isFinite ? max(0, playbackInterval) : 0
    }

    deinit {
        playback?.cancel()
        channel.continuation.finish()
    }

    public nonisolated func events() -> AsyncStream<BLEClientEvent> { channel.stream }

    private func emit(_ event: BLEClientEvent) {
        channel.continuation.yield(event)
    }

    public func startScanning(includeAllDevices: Bool = false) {
        emit(.stateChanged(.scanning))
        emit(.discovered([.init(id: deviceID, name: label, rssi: -45, advertisesFTMS: true)]))
    }

    public func stopScanning() {
        if playback == nil { emit(.stateChanged(.idle)) }
    }

    public func connect(to deviceID: UUID) {
        guard deviceID == self.deviceID else { return }
        playback?.cancel()
        assembler = .init()
        dropoutBegan = nil
        emit(.stateChanged(.connecting(deviceName: label)))
        emit(.stateChanged(.connected(deviceName: label)))
        let start = Date()
        for event in assembler.receive(FTMSSyntheticFixtures.encodeFeatureFlags(features),
            characteristicUUID: FTMSConstants.featureUUID, receivedAt: start, monotonicSeconds: 0) {
            emit(event)
        }
        playback = Task { [weak self, scenario, playbackInterval, threshold = assembler.staleThresholdSeconds] in
            var previous = 0.0
            for frame in FTMSSyntheticFixtures.frames(for: scenario) {
                let delay = frame.seconds - previous
                let gap = delay > threshold
                do {
                    if gap {
                        if playbackInterval > 0 { try await Task.sleep(for: .seconds(threshold * playbackInterval)) }
                        await self?.beginDropout()
                    }
                    if playbackInterval > 0 {
                        try await Task.sleep(for: .seconds((gap ? delay - threshold : delay) * playbackInterval))
                    }
                } catch { return }
                guard !Task.isCancelled else { return }
                await self?.play(frame.data, at: frame.seconds, start: start, resumed: gap)
                previous = frame.seconds
            }
            await self?.complete()
        }
    }

    private func beginDropout() {
        guard !Task.isCancelled, let last = assembler.lastDate else { return }
        if let sample = assembler.flush() { emit(.sampleReceived(sample)) }
        dropoutBegan = Date()
        emit(.signalStale(since: last))
        emit(.stateChanged(.reconnecting(deviceName: label)))
    }

    private func play(_ data: Data, at seconds: TimeInterval, start: Date, resumed: Bool) {
        guard !Task.isCancelled else { return }
        let now = start.addingTimeInterval(seconds)
        let events = assembler.receive(data, characteristicUUID: FTMSConstants.treadmillDataUUID,
                                       receivedAt: now, monotonicSeconds: seconds)
        if resumed {
            dropoutBegan = nil
            emit(.stateChanged(.connected(deviceName: label)))
            emit(.signalResumed(at: now))
        }
        for event in events { emit(event) }
    }

    private func complete() {
        if !Task.isCancelled { disconnect() }
    }

    public func disconnect() {
        playback?.cancel()
        playback = nil
        if let sample = assembler.flush() { emit(.sampleReceived(sample)) }
        emit(.stateChanged(.disconnected(reason: nil)))
    }

    public func finalizeSessionRecord(machineLabel: String?) async -> TreadmillSessionRecord? {
        disconnect()
        var record = assembler.finalize(machineLabel: machineLabel ?? label, featureFlags: features, captureMode: .syntheticDemo)
        if let dropoutBegan, let last = assembler.lastDate {
            let elapsed = playbackInterval > 0 ? max(0, Date().timeIntervalSince(dropoutBegan)) / playbackInterval : 0
            record.endDate = last.addingTimeInterval(assembler.staleThresholdSeconds + elapsed)
            record.interruptionIntervals.append(.init(start: last, end: record.endDate))
        }
        return record
    }

    public func sessionRecord() -> TreadmillSessionRecord {
        var snapshot = assembler
        return snapshot.finalize(machineLabel: label, featureFlags: features, captureMode: .syntheticDemo)
    }
}
