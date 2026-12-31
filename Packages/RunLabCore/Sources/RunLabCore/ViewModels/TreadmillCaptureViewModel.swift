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

    public static let defaultMaxDiagnosticPackets = 5_000

    private let liveClient: any TreadmillBLEClientProtocol
    private var activeReplayClient: FTMSReplayClient?
    @ObservationIgnored private var liveEventsTask: Task<Void, Never>?
    @ObservationIgnored private var replayEventsTask: Task<Void, Never>?
    @ObservationIgnored private var autoConnectTask: Task<Void, Never>?
    private var autoConnectEnabled = false
    private var preferredAutoConnectName: String?
    private var autoConnectDelaySeconds: TimeInterval = 2.0

    private var recordedSamples: [TreadmillSample] = []
    private var pauseIntervals: [TimeIntervalWindow] = []
    private var pauseStartedAt: Date?
    private var recordingStartedAt: Date?
    private var staleStartedAt: Date?
    private let maxDiagnosticPackets: Int

    public init(
        liveClient: any TreadmillBLEClientProtocol,
        maxDiagnosticPackets: Int = TreadmillCaptureViewModel.defaultMaxDiagnosticPackets
    ) {
        self.liveClient = liveClient
        self.maxDiagnosticPackets = max(1, maxDiagnosticPackets)
        attachLiveStream()
    }

    deinit {
        autoConnectTask?.cancel()
        liveEventsTask?.cancel()
        replayEventsTask?.cancel()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public func startScanning(
        preferredDeviceName: String? = nil,
        autoConnect: Bool = false,
        autoConnectDelaySeconds: TimeInterval = 2.0
    ) async {
        if isReplayMode { await stopReplay() }
        autoConnectTask?.cancel()
        autoConnectTask = nil
        autoConnectEnabled = autoConnect
        let trimmed = preferredDeviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        preferredAutoConnectName = (trimmed?.isEmpty == false) ? trimmed : nil
        self.autoConnectDelaySeconds = max(0, autoConnectDelaySeconds)
        discoveredDevices = []
        resetTelemetryCounters()
        await liveClient.startScanning()
    }

    public func stopScanning() async {
        autoConnectTask?.cancel()
        autoConnectTask = nil
        autoConnectEnabled = false
        discoveredDevices = []
        await liveClient.stopScanning()
    }

    public func clearDiscoveredDevices() {
        autoConnectTask?.cancel()
        autoConnectTask = nil
        autoConnectEnabled = false
        discoveredDevices = []
    }

    public func connect(to device: DiscoveredTreadmill) async {
        if isReplayMode { await stopReplay() }
        autoConnectTask?.cancel()
        autoConnectTask = nil
        autoConnectEnabled = false
        discoveredDevices = []
        resetTelemetryCounters()
        connectedDeviceName = device.name
        await liveClient.connect(to: device.id)
    }

    public func disconnect() async {
        autoConnectTask?.cancel()
        autoConnectTask = nil
        autoConnectEnabled = false
        if isReplayMode {
            await stopReplay()
        } else {
            await liveClient.disconnect()
            connectedDeviceName = nil
            discoveredDevices = []
            isSignalStale = false
        }
    }

    public func startRecording() {
        let now = Date()
        if !isReplayMode { liveClient.beginSession() }
        recordedSamples = []
        pauseIntervals = []
        pauseStartedAt = nil
        staleStartedAt = isSignalStale ? now : nil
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

        if let staleStartedAt, !isReplayMode {
            pauseIntervals.append(.init(start: staleStartedAt, end: now))
        }
        staleStartedAt = nil
        let trimmed = machineLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed?.isEmpty == false ? trimmed : connectedDeviceName
        let client: any TreadmillBLEClientProtocol = activeReplayClient ?? liveClient
        let pauses = pauseIntervals
        let start = recordedSamples.first?.timestamp ?? recordingStartedAt ?? now
        let fallback = TreadmillSessionRecord(
            startDate: start, endDate: max(start, recordedSamples.last?.timestamp ?? now),
            captureMode: isReplayMode ? .syntheticDemo : .ftmsLive,
            machineLabel: label ?? "FTMS Treadmill", featureFlags: featureFlags, samples: recordedSamples,
            totalDistanceMeters: recordedSamples.last { $0.cumulativeDistanceMeters != nil }?.cumulativeDistanceMeters,
            totalDistanceProvenance: distanceProvenance, parserWarnings: parserWarnings
        )
        var record = await client.finalizeSessionRecord(machineLabel: label) ?? fallback
        record.featureFlags = record.featureFlags ?? fallback.featureFlags
        for warning in fallback.parserWarnings where !record.parserWarnings.contains(warning) {
            record.parserWarnings.append(warning)
        }
        if !pauses.isEmpty {
            record.samples.removeAll { sample in
                pauses.contains { $0.start < sample.timestamp && sample.timestamp < $0.end }
            }
        }
        record.interruptionIntervals = SourceDeduplicator.mergedWindows(record.interruptionIntervals + pauses)
        if let last = record.interruptionIntervals.last {
            record.endDate = max(record.endDate, last.end)
        }
        recordedSampleCount = record.samples.count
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
                guard !Task.isCancelled, let self else { break }
                self.handleEvent(event)
            }
        }

        await replay.startScanning()
        await replay.connect(to: replay.deviceID)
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
                guard !Task.isCancelled, let self else { break }
                if !self.isReplayMode { self.handleEvent(event) }
            }
        }
    }

    private func resetTelemetryCounters() {
        recordingStartedAt = nil
        staleStartedAt = nil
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

    private func handleEvent(_ event: BLEClientEvent) {
        switch event {
        case .stateChanged(let state):
            connectionState = state
            switch state {
            case .connected(let name):
                autoConnectTask?.cancel()
                autoConnectTask = nil
                autoConnectEnabled = false
                connectedDeviceName = name
            case .idle:
                autoConnectTask?.cancel()
                autoConnectTask = nil
            case .disconnected, .poweredOff, .unauthorized, .unsupported:
                autoConnectTask?.cancel()
                autoConnectTask = nil
                autoConnectEnabled = false
                if case .disconnected = state {
                    connectedDeviceName = nil
                }
            default:
                break
            }
        case .discovered(let devices):
            discoveredDevices = devices
            evaluateAutoConnect(for: devices)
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
            if isRecording && staleStartedAt == nil {
                staleStartedAt = since
            }
        case .signalResumed(let at):
            isSignalStale = false
            if let start = staleStartedAt {
                pauseIntervals.append(TimeIntervalWindow(start: start, end: at))
                staleStartedAt = nil
            }
        }
    }

    private func evaluateAutoConnect(for devices: [DiscoveredTreadmill]) {
        guard autoConnectEnabled, connectionState == .scanning, !devices.isEmpty else {
            if devices.isEmpty {
                autoConnectTask?.cancel()
                autoConnectTask = nil
            }
            return
        }

        if let preferred = preferredAutoConnectName?.lowercased(),
           let match = devices.first(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == preferred }) {
            autoConnectTask?.cancel()
            autoConnectTask = nil
            autoConnectEnabled = false
            Task { [weak self] in
                await self?.connect(to: match)
            }
            return
        }

        if devices.count == 1, let sole = devices.first {
            guard autoConnectTask == nil else { return }
            let delay = autoConnectDelaySeconds
            autoConnectTask = Task { [weak self] in
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                guard let self,
                      !Task.isCancelled,
                      self.autoConnectEnabled,
                      self.connectionState == .scanning,
                      self.discoveredDevices.count == 1,
                      self.discoveredDevices.first?.id == sole.id else {
                    return
                }
                await self.connect(to: sole)
            }
        } else {
            autoConnectTask?.cancel()
            autoConnectTask = nil
        }
    }
}
