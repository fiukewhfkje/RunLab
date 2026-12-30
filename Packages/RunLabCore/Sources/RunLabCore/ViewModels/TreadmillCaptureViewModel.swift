import Foundation
import Observation

@Observable
@MainActor
public final class TreadmillCaptureViewModel {
    public private(set) var connectionState: BLEConnectionState = .idle
    public private(set) var discoveredDevices: [DiscoveredTreadmill] = []
    public private(set) var connectedDeviceName: String?
    public private(set) var featureFlags: TreadmillFeatureFlags?

    public private(set) var isRecording: Bool = false
    public private(set) var isPaused: Bool = false
    public private(set) var isSignalStale: Bool = false
    public private(set) var isReplayMode: Bool = false
    public var selectedReplayScenario: FTMSReplayScenario = .rollingHills
    public var includeAllBluetoothDevices: Bool = false

    public private(set) var latestSpeedMetersPerSecond: Double?
    public private(set) var latestInclinePercent: Double?
    public private(set) var cumulativeDistanceMeters: Double?
    public private(set) var distanceProvenance: MeasurementProvenance = .treadmillMeasured
    public private(set) var elapsedSeconds: TimeInterval = 0
    public private(set) var packetCount: Int = 0
    public private(set) var recordedSampleCount: Int = 0
    public private(set) var diagnosticPackets: [BLEDiagnosticPacket] = []
    public private(set) var parserWarnings: [String] = []
    public private(set) var lastFinalizedSession: TreadmillSessionRecord?

    private let liveClient: any TreadmillBLEClientProtocol
    private var activeReplayClient: FTMSReplayClient?
    private var liveEventsTask: Task<Void, Never>?
    private var replayEventsTask: Task<Void, Never>?

    private var recordedSamples: [TreadmillSample] = []
    private var pauseIntervals: [TimeIntervalWindow] = []
    private var pauseStartedAt: Date?
    private var recordingStartedAt: Date?
    private var staleStartedAt: Date?
    private let maxDiagnosticPackets = 100

    public init(liveClient: any TreadmillBLEClientProtocol) {
        self.liveClient = liveClient
        attachLiveStream()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public func startScanning() async {
        stopReplayIfActive()
        await liveClient.startScanning(includeAllDevices: includeAllBluetoothDevices)
    }

    public func stopScanning() async {
        await liveClient.stopScanning()
    }

    public func connect(to device: DiscoveredTreadmill) async {
        stopReplayIfActive()
        connectedDeviceName = device.name
        await liveClient.connect(to: device.id)
    }

    public func disconnect() async {
        if isReplayMode {
            await stopReplay()
        } else {
            await liveClient.disconnect()
            connectedDeviceName = nil
            isSignalStale = false
        }
    }

    public func startRecording() {
        let now = Date()
        recordedSamples = []
        pauseIntervals = []
        pauseStartedAt = nil
        staleStartedAt = nil
        recordingStartedAt = now
        elapsedSeconds = 0
        recordedSampleCount = 0
        isRecording = true
        isPaused = false
        lastFinalizedSession = nil
    }

    public func pauseRecording() {
        guard isRecording, !isPaused else { return }
        isPaused = true
        pauseStartedAt = Date()
    }

    public func resumeRecording() {
        guard isRecording, isPaused else { return }
        if let start = pauseStartedAt {
            pauseIntervals.append(TimeIntervalWindow(start: start, end: Date()))
        }
        pauseStartedAt = nil
        isPaused = false
    }

    public func stopAndFinalize(machineLabel: String? = nil) async -> TreadmillSessionRecord? {
        guard isRecording else { return nil }
        let now = Date()
        if let pauseStart = pauseStartedAt {
            pauseIntervals.append(TimeIntervalWindow(start: pauseStart, end: now))
            pauseStartedAt = nil
        }
        isRecording = false
        isPaused = false

        let resolvedLabel = machineLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? machineLabel!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (connectedDeviceName ?? "FTMS Treadmill")

        if isReplayMode, let replay = activeReplayClient {
            let record = await replay.sessionRecord()
            lastFinalizedSession = record
            return record
        }

        let startDate = recordedSamples.first?.timestamp ?? recordingStartedAt ?? now
        let endDate = recordedSamples.last?.timestamp ?? now
        let totalDistance = recordedSamples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters

        let record = TreadmillSessionRecord(
            startDate: startDate,
            endDate: max(startDate, endDate),
            captureMode: isReplayMode ? .syntheticDemo : .ftmsLive,
            machineLabel: resolvedLabel,
            featureFlags: featureFlags,
            samples: recordedSamples,
            interruptionIntervals: pauseIntervals,
            counterResetTimestamps: [],
            totalDistanceMeters: totalDistance,
            totalDistanceProvenance: distanceProvenance,
            parserWarnings: parserWarnings
        )
        lastFinalizedSession = record
        return record
    }

    public func startReplay(scenario: FTMSReplayScenario? = nil, playbackInterval: TimeInterval = 0.2) async {
        let target = scenario ?? selectedReplayScenario
        selectedReplayScenario = target
        await stopReplay()
        await liveClient.stopScanning()

        isReplayMode = true
        resetTelemetryCounters()
        startRecording()

        let replay = FTMSReplayClient(scenario: target, playbackInterval: playbackInterval)
        activeReplayClient = replay
        let stream = replay.events()
        replayEventsTask = Task { [weak self] in
            for await event in stream {
                await MainActor.run {
                    self?.handleEvent(event, fromReplay: true)
                }
            }
        }

        await replay.startScanning(includeAllDevices: false)
        // Wait briefly for deterministic discovered device emission, then connect.
        try? await Task.sleep(for: .milliseconds(25))
        if let device = discoveredDevices.first {
            connectedDeviceName = device.name
            await replay.connect(to: device.id)
        }
    }

    public func stopReplay() async {
        replayEventsTask?.cancel()
        replayEventsTask = nil
        if let replay = activeReplayClient {
            await replay.disconnect()
            activeReplayClient = nil
        }
        isReplayMode = false
        isRecording = false
        isPaused = false
        isSignalStale = false
        connectionState = .idle
        connectedDeviceName = nil
        discoveredDevices = []
    }

    public func clearDiagnostics() {
        diagnosticPackets = []
        parserWarnings = []
    }

    // MARK: - Private stream handling

    private func attachLiveStream() {
        let stream = liveClient.events()
        liveEventsTask = Task { [weak self] in
            for await event in stream {
                await MainActor.run {
                    guard let self, !self.isReplayMode else { return }
                    self.handleEvent(event, fromReplay: false)
                }
            }
        }
    }

    private func stopReplayIfActive() {
        guard isReplayMode else { return }
        replayEventsTask?.cancel()
        replayEventsTask = nil
        let replay = activeReplayClient
        activeReplayClient = nil
        isReplayMode = false
        if let replay {
            Task { await replay.disconnect() }
        }
    }

    private func resetTelemetryCounters() {
        latestSpeedMetersPerSecond = nil
        latestInclinePercent = nil
        cumulativeDistanceMeters = nil
        distanceProvenance = .treadmillMeasured
        elapsedSeconds = 0
        packetCount = 0
        recordedSampleCount = 0
        featureFlags = nil
        isSignalStale = false
        diagnosticPackets = []
        parserWarnings = []
    }

    private func handleEvent(_ event: BLEClientEvent, fromReplay: Bool) {
        switch event {
        case .stateChanged(let state):
            connectionState = state
            if case .connected(let name) = state {
                connectedDeviceName = name
            }
        case .discovered(let devices):
            discoveredDevices = devices
        case .featureFlagsRead(let flags):
            featureFlags = flags
        case .sampleReceived(let sample):
            packetCount += 1
            isSignalStale = false
            if let speed = sample.speedMetersPerSecond {
                latestSpeedMetersPerSecond = speed
            }
            if let incline = sample.inclinePercent {
                latestInclinePercent = incline
            } else if sample.qualityFlag == .gap {
                latestInclinePercent = nil
            }
            if let dist = sample.cumulativeDistanceMeters {
                cumulativeDistanceMeters = dist
                distanceProvenance = sample.distanceProvenance
            }
            if let start = recordingStartedAt {
                elapsedSeconds = max(elapsedSeconds, sample.timestamp.timeIntervalSince(start))
            } else {
                elapsedSeconds = sample.elapsedMonotonicSeconds
            }
            if isRecording && !isPaused {
                recordedSamples.append(sample)
                recordedSampleCount = recordedSamples.count
            }
        case .diagnosticPacket(let packet):
            diagnosticPackets.insert(packet, at: 0)
            if diagnosticPackets.count > maxDiagnosticPackets {
                diagnosticPackets.removeLast(diagnosticPackets.count - maxDiagnosticPackets)
            }
            if let warning = packet.warning, !parserWarnings.contains(warning) {
                parserWarnings.append(warning)
            }
        case .signalStale(let since):
            isSignalStale = true
            if isRecording && !isPaused && staleStartedAt == nil {
                staleStartedAt = since
            }
        case .signalResumed(let at):
            isSignalStale = false
            if let start = staleStartedAt {
                pauseIntervals.append(TimeIntervalWindow(start: start, end: at))
                staleStartedAt = nil
            }
        }
        _ = fromReplay
    }
}
