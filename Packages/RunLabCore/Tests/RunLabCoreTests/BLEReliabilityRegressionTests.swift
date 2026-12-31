import Foundation
import Testing
@testable import RunLabCore

private final class ReliabilityMockBLE: TreadmillBLEClientProtocol, @unchecked Sendable {
    let channel = AsyncStream<BLEClientEvent>.makeStream()
    var scanCount = 0
    var connectCount = 0
    var beginSessionCount = 0

    func events() -> AsyncStream<BLEClientEvent> { channel.stream }
    func emit(_ event: BLEClientEvent) { channel.continuation.yield(event) }
    func startScanning() async { scanCount += 1 }
    func stopScanning() async {}
    func connect(to deviceID: UUID) async { connectCount += 1 }
    func disconnect() async {}
    @MainActor func beginSession() { beginSessionCount += 1 }
}

@Suite("BLE reliability regressions")
struct BLEReliabilityRegressionTests {
    private let baseDate = Date(timeIntervalSince1970: 1_767_100_000)

    @MainActor private func eventually(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready() && ContinuousClock.now < deadline {
            await Task.yield()
        }
        try #require(ready())
    }

    @MainActor @Test func delayedSaveAfterBeltStopsEndsAtLastSample() async throws {
        let ble = ReliabilityMockBLE()
        var now = baseDate
        let vm = TreadmillCaptureViewModel(liveClient: ble, nowProvider: { now })
        ble.emit(.stateChanged(.connected(deviceName: "T6")))
        try await eventually { vm.isConnected }
        vm.startRecording()
        for second in [0.0, 239.0] {
            now = baseDate.addingTimeInterval(second)
            ble.emit(.sampleReceived(.init(timestamp: now, elapsedMonotonicSeconds: second,
                                           speedMetersPerSecond: 3, cumulativeDistanceMeters: second * 3)))
        }
        ble.emit(.signalStale(since: now))
        try await eventually { vm.isSignalStale }
        now.addTimeInterval(143)
        let record = try #require(await vm.stopAndFinalize())
        let session = MatchedRunSession(treadmillSession: record)
        #expect(record.window.duration == 239)
        #expect(record.interruptionIntervals.isEmpty)
        #expect(session.activeDurationSeconds == 239)
        #expect(WorkoutAnalyzer.analyze(session: session).averageSpeedMetersPerSecond == 3)
    }

    @MainActor @Test func quietTreadmillStartsAndRecoversWithoutResettingCapture() async throws {
        let ble = ReliabilityMockBLE()
        let vm = TreadmillCaptureViewModel(liveClient: ble)
        ble.emit(.stateChanged(.connected(deviceName: "T6")))
        ble.emit(.signalStale(since: Date()))
        ble.emit(.sampleReceived(.init(timestamp: Date(), elapsedMonotonicSeconds: 0, speedMetersPerSecond: 0)))
        ble.emit(.signalStale(since: Date()))
        try await eventually { vm.packetCount == 1 && vm.latestSpeedMetersPerSecond == nil }
        #expect(vm.isConnected && !vm.isSignalStale)
        vm.startRecording()
        #expect(vm.waitingForTelemetry)
        #expect(ble.beginSessionCount == 1)
        ble.emit(.sampleReceived(.init(timestamp: Date(), elapsedMonotonicSeconds: 1, speedMetersPerSecond: 2)))
        try await eventually { vm.recordedSampleCount == 1 }
        #expect(!vm.waitingForTelemetry)
        ble.emit(.signalStale(since: Date()))
        try await eventually { vm.waitingForTelemetry }
        #expect(vm.latestSpeedMetersPerSecond == nil)
        ble.emit(.signalResumed(at: Date()))
        ble.emit(.sampleReceived(.init(timestamp: Date(), elapsedMonotonicSeconds: 7, speedMetersPerSecond: 3)))
        try await eventually { vm.recordedSampleCount == 2 }
        #expect(!vm.waitingForTelemetry && vm.isRecording)
    }

    @MainActor @Test func timerStartsAtFirstReadingAndFreezesAfterEnding() async throws {
        let ble = ReliabilityMockBLE()
        let vm = TreadmillCaptureViewModel(liveClient: ble, nowProvider: { baseDate })
        vm.startRecording()
        for second in [78, 79, 80] {
            ble.emit(.sampleReceived(.init(timestamp: baseDate.addingTimeInterval(Double(second)),
                                           elapsedMonotonicSeconds: Double(second), speedMetersPerSecond: 2)))
            if second == 79 {
                try await eventually { vm.recordedSampleCount == 2 }
                #expect(vm.elapsedSeconds == 1)
                #expect(vm.displayElapsedSeconds(at: baseDate.addingTimeInterval(80)) == 2)
                ble.emit(.signalStale(since: baseDate.addingTimeInterval(79)))
                try await eventually { vm.isSignalStale }
                #expect(vm.displayElapsedSeconds(at: baseDate.addingTimeInterval(100)) == 1)
                _ = await vm.stopAndFinalize()
                #expect(vm.displayElapsedSeconds(at: baseDate.addingTimeInterval(101)) == 0)
            }
        }
        try await eventually { vm.packetCount == 3 }
        #expect(vm.elapsedSeconds == 1)
    }

    @Test func idleTimeoutFollowsMovementAndNeverRunsDuringRecording() {
        var policy = FTMSConnectionPolicy()
        let start = ContinuousClock.now
        _ = policy.requestSubscription()
        policy.confirmSubscription(now: start)
        #expect(policy.idleDeadline == start.advanced(by: .seconds(300)))
        policy.resetIdleDeadline(now: start.advanced(by: .seconds(240)))
        #expect(policy.idleDeadline == start.advanced(by: .seconds(540)))
        policy.beginRecording()
        policy.resetIdleDeadline()
        #expect(policy.idleDeadline == nil)
        policy.endRecording(now: start.advanced(by: .seconds(900)))
        #expect(policy.idleDeadline == start.advanced(by: .seconds(1200)))
        _ = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(policy.idleDeadline == nil)
    }

    @Test func oneSubscriptionPerLinkAndOneRetryPerSelection() {
        var policy = FTMSConnectionPolicy()
        let initialRequest = policy.requestSubscription()
        #expect(initialRequest)
        let duplicateRequest = policy.requestSubscription()
        #expect(!duplicateRequest)
        policy.confirmSubscription()
        policy.beginRecording()
        let activeRequest = policy.requestSubscription()
        #expect(!activeRequest)
        let firstRetry = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(firstRetry)
        let reconnectRequest = policy.requestSubscription()
        #expect(reconnectRequest)
        policy.confirmSubscription()
        let secondRetry = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(!secondRetry)
    }

    @Test func noRetriesDuringSetupIdleSilenceOrAfterSaving() {
        var policy = FTMSConnectionPolicy()
        let setupRequest = policy.requestSubscription()
        #expect(setupRequest)
        let setupRetry = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(!setupRetry)
        let idleRequest = policy.requestSubscription()
        #expect(idleRequest)
        policy.confirmSubscription()
        let idleRetry = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(!idleRetry)
        let silentRequest = policy.requestSubscription()
        #expect(silentRequest)
        policy.confirmSubscription()
        policy.beginRecording()
        let silentRetry = policy.disconnectAndShouldRetry(receivedData: false)
        #expect(!silentRetry)
        let finalRequest = policy.requestSubscription()
        #expect(finalRequest)
        policy.confirmSubscription()
        policy.endRecording()
        let finalRetry = policy.disconnectAndShouldRetry(receivedData: true)
        #expect(!finalRetry)
    }

    @Test func shortDisconnectBreaksSpeedIntegrationAndRecordsGap() throws {
        let speedPacket = try FTMSParser.parseTreadmillData(Data([0x00, 0x00, 0x38, 0x04]))
        let inclinePacket = try FTMSParser.parseTreadmillData(Data([0x09, 0x00, 0x14, 0x00, 0x00, 0x00]))
        var assembler = FTMSSessionAssembler(staleThresholdSeconds: 5)

        #expect(assembler.markDisconnected() == nil)
        #expect(assembler.interruptionIntervals.isEmpty)

        assembler.consume(speedPacket, receivedAt: baseDate, monotonicSeconds: 0)
        assembler.consume(speedPacket, receivedAt: baseDate.addingTimeInterval(1), monotonicSeconds: 1)
        let flushed = assembler.markDisconnected()
        #expect(flushed != nil)

        assembler.consume(speedPacket, receivedAt: baseDate.addingTimeInterval(2), monotonicSeconds: 2)
        assembler.consume(inclinePacket, receivedAt: baseDate.addingTimeInterval(2.1), monotonicSeconds: 2.1)
        assembler.consume(speedPacket, receivedAt: baseDate.addingTimeInterval(3), monotonicSeconds: 3)

        let record = assembler.finalize(machineLabel: "Test", featureFlags: nil, captureMode: .ftmsLive)
        #expect(record.interruptionIntervals == [
            TimeIntervalWindow(start: baseDate.addingTimeInterval(1), end: baseDate.addingTimeInterval(2))
        ])
        #expect(record.samples.count == 4)
        #expect(record.samples[2].qualityFlag == .gap)
        #expect(record.samples[2].inclinePercent == 2.0)
        #expect(record.totalDistanceProvenance == .derived)
        let total = try #require(record.totalDistanceMeters)
        #expect(abs(total - 6.0) < 1e-9)
    }

    @MainActor
    @Test func manualPauseIntervalsAreSeparatedFromStaleAndClampedToStart() async throws {
        let ble = ReliabilityMockBLE()
        let vm = TreadmillCaptureViewModel(liveClient: ble)
        let device = DiscoveredTreadmill(id: UUID(), name: "BowFlex T6", rssi: -50, advertisesFTMS: true)
        ble.emit(.stateChanged(.connected(deviceName: device.name)))
        try await eventually { vm.isConnected }

        let beforeStart = Date()
        vm.startRecording()
        let afterStart = Date()

        ble.emit(.signalStale(since: beforeStart.addingTimeInterval(-10)))
        try await eventually { vm.isSignalStale }
        try await Task.sleep(for: .milliseconds(30))
        let resumedAt = Date()
        ble.emit(.signalResumed(at: resumedAt))
        try await eventually { !vm.isSignalStale }

        let pauseBegin = Date()
        vm.pauseRecording()
        try await Task.sleep(for: .milliseconds(40))
        vm.resumeRecording()
        let pauseEnd = Date()

        ble.emit(.stateChanged(.disconnected(reason: "Connection lost")))
        try await eventually { vm.isSignalStale }
        try await Task.sleep(for: .milliseconds(30))

        let record = try #require(await vm.stopAndFinalize(machineLabel: "BowFlex T6"))
        #expect(record.captureMode == .ftmsLive)

        let manualPauses = try #require(record.manualPauseIntervals)
        #expect(manualPauses.count == 1)
        #expect(manualPauses[0].start >= pauseBegin.addingTimeInterval(-0.01))
        #expect(manualPauses[0].end <= pauseEnd.addingTimeInterval(0.05))

        #expect(record.interruptionIntervals.count == 3)
        let firstGap = record.interruptionIntervals[0]
        #expect(firstGap.start >= beforeStart)
        #expect(firstGap.start <= afterStart)
        #expect(record.interruptionIntervals.last?.end == record.endDate)
    }

    @MainActor
    @Test func reconnectStaysStaleUntilResumedAndDisconnectWithoutPriorStaleSetsEmptyManualPauses() async throws {
        let ble = ReliabilityMockBLE()
        let vm = TreadmillCaptureViewModel(liveClient: ble)
        ble.emit(.stateChanged(.connected(deviceName: "BowFlex T6")))
        try await eventually { vm.isConnected }

        vm.startRecording()
        let sampleTime = Date()
        ble.emit(.sampleReceived(.init(
            timestamp: sampleTime,
            elapsedMonotonicSeconds: 1,
            speedMetersPerSecond: 2.5
        )))
        try await eventually { vm.recordedSampleCount == 1 }

        ble.emit(.stateChanged(.reconnecting(deviceName: "BowFlex T6")))
        try await eventually { vm.isSignalStale }

        ble.emit(.stateChanged(.connected(deviceName: "BowFlex T6")))
        try await eventually { vm.isConnected }
        #expect(vm.isSignalStale)

        try await Task.sleep(for: .milliseconds(30))
        let record = try #require(await vm.stopAndFinalize())
        #expect(record.manualPauseIntervals == [])
        #expect(record.endDate == sampleTime)
        #expect(record.interruptionIntervals.isEmpty)
    }

    @MainActor
    @Test func activeSessionRejectsManualScanConnectAndReplay() async throws {
        let ble = ReliabilityMockBLE()
        let vm = TreadmillCaptureViewModel(liveClient: ble)
        let device = DiscoveredTreadmill(id: UUID(), name: "BowFlex T6", rssi: -55, advertisesFTMS: true)
        let other = DiscoveredTreadmill(id: UUID(), name: "Horizon T101", rssi: -60, advertisesFTMS: true)

        ble.emit(.stateChanged(.connected(deviceName: device.name)))
        try await eventually { vm.isConnected }

        await vm.startScanning()
        await vm.connect(to: other)
        #expect(ble.scanCount == 0)
        #expect(ble.connectCount == 0)
        #expect(vm.connectedDeviceName == device.name)

        vm.startRecording()
        ble.emit(.sampleReceived(.init(
            timestamp: Date(),
            elapsedMonotonicSeconds: 1,
            speedMetersPerSecond: 2.8
        )))
        try await eventually { vm.recordedSampleCount == 1 }

        ble.emit(.stateChanged(.disconnected(reason: "Connection lost")))
        try await eventually { !vm.isConnected && vm.isSignalStale }

        await vm.startScanning()
        await vm.connect(to: other)
        await vm.startReplay(scenario: .rollingHills, playbackInterval: 0)

        #expect(ble.scanCount == 0)
        #expect(ble.connectCount == 0)
        #expect(!vm.isReplayMode)
        #expect(vm.isRecording)
        #expect(vm.recordedSampleCount == 1)
        #expect(vm.connectedDeviceName == device.name)
    }
}
