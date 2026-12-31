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

    private var distance = RecordingDistance()
    private var recordedSamples: [TreadmillSample] = []
    private var manualPauseIntervals: [TimeIntervalWindow] = []
    private var staleIntervals: [TimeIntervalWindow] = []
    private var pauseStartedAt: Date?
    private var recordingStartedAt: Date?
    private var staleStartedAt: Date?
    private let nowProvider: () -> Date
    private let maxDiagnosticPackets: Int

    public init(
        liveClient: any TreadmillBLEClientProtocol,
        maxDiagnosticPackets: Int = TreadmillCaptureViewModel.defaultMaxDiagnosticPackets,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.liveClient = liveClient
        self.nowProvider = nowProvider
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

    private var hasActiveLivePeripheral: Bool {
        guard !isReplayMode else { return false }
        switch connectionState {
        case .connecting, .connected, .reconnecting: return true
        default: return false
        }
    }

    public func startScanning(
        preferredDeviceName: String? = nil,
        autoConnect: Bool = false,
        autoConnectDelaySeconds: TimeInterval = 2.0
    ) async {
        guard isReplayMode || (!isRecording && !hasActiveLivePeripheral) else { return }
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
        guard isReplayMode || (!isRecording && !hasActiveLivePeripheral) else { return }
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

    public var waitingForTelemetry: Bool {
        isRecording && !isReplayMode && !isPaused && (recordedSampleCount == 0 || isSignalStale)
    }

    public func displayElapsedSeconds(at date: Date) -> TimeInterval {
        guard isRecording else { return 0 }
        guard !isReplayMode, !isSignalStale, let first = recordedSamples.first,
              let last = recordedSamples.last else { return elapsedSeconds }
        let end = min(pauseStartedAt ?? date, last.timestamp.addingTimeInterval(1.5))
        let interval = TimeIntervalWindow(start: first.timestamp, end: end)
        let paused = manualPauseIntervals.reduce(0) { $0 + interval.overlapDuration(with: $1) }
        return max(elapsedSeconds, interval.duration - paused)
    }

    public func startRecording() {
        guard !isRecording else { return }
        let now = nowProvider()
        if !isReplayMode { liveClient.beginSession() }
        recordedSamples = []
        distance = RecordingDistance()
        cumulativeDistanceMeters = nil
        manualPauseIntervals = []
        staleIntervals = []
        pauseStartedAt = nil
        isSignalStale = false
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
        pauseStartedAt = nowProvider()
    }

    public func resumeRecording() {
        guard isRecording, isPaused else { return }
        if let start = pauseStartedAt {
            manualPauseIntervals.append(TimeIntervalWindow(start: start, end: nowProvider()))
        }
        pauseStartedAt = nil
        isPaused = false
    }

    public func stopAndFinalize(machineLabel: String? = nil) async -> TreadmillSessionRecord? {
        guard isRecording else { return nil }
        let now = nowProvider()
        if let pauseStart = pauseStartedAt {
            manualPauseIntervals.append(TimeIntervalWindow(start: pauseStart, end: now))
            pauseStartedAt = nil
        }
        isRecording = false
        isPaused = false

        if let staleStartedAt, !isReplayMode {
            staleIntervals.append(.init(start: staleStartedAt, end: now))
        }
        staleStartedAt = nil
        let trimmed = machineLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed?.isEmpty == false ? trimmed : connectedDeviceName
        let client: any TreadmillBLEClientProtocol = activeReplayClient ?? liveClient
        let explicitPauses = SourceDeduplicator.mergedWindows(manualPauseIntervals)
        let allInterruptions = SourceDeduplicator.mergedWindows(manualPauseIntervals + staleIntervals)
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
        if record.captureMode == .ftmsLive {
            record.manualPauseIntervals = explicitPauses
            record.normalizeRecordedDistance()
        }
        if !allInterruptions.isEmpty {
            record.samples.removeAll { sample in
                allInterruptions.contains { $0.start < sample.timestamp && sample.timestamp < $0.end }
            }
        }
        record.interruptionIntervals = SourceDeduplicator.mergedWindows(record.interruptionIntervals + allInterruptions)
        if let last = record.interruptionIntervals.last {
            record.endDate = max(record.endDate, last.end)
            record.trimTrailingSignalLoss()
        }
        if !isReplayMode, case .disconnected = connectionState {
            connectedDeviceName = nil
        }
        recordedSampleCount = record.samples.count
        lastFinalizedSession = record
        return record
    }

    public func startReplay(scenario: FTMSReplayScenario? = nil, playbackInterval: TimeInterval = 0.2) async {
        guard isReplayMode || !isRecording else { return }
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

    private func clampedStaleStart(_ candidate: Date) -> Date {
        if let recordingStartedAt {
            return max(candidate, recordingStartedAt)
        }
        return candidate
    }

    private func markLiveSignalStale(since candidate: Date? = nil) {
        guard !isReplayMode else { return }
        if isRecording {
            isSignalStale = true
            if staleStartedAt == nil {
                staleStartedAt = clampedStaleStart(candidate ?? recordedSamples.last?.timestamp ?? nowProvider())
            }
        } else {
            isSignalStale = false
        }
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
            case .reconnecting:
                markLiveSignalStale()
            case .idle:
                autoConnectTask?.cancel()
                autoConnectTask = nil
            case .disconnected, .poweredOff, .unauthorized, .unsupported:
                autoConnectTask?.cancel()
                autoConnectTask = nil
                autoConnectEnabled = false
                markLiveSignalStale()
                if case .disconnected = state, !isRecording {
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
                if isRecording && !isReplayMode {
                    var pauses = manualPauseIntervals
                    if let pauseStartedAt { pauses.append(.init(start: pauseStartedAt, end: sample.timestamp)) }
                    cumulativeDistanceMeters = distance.append(sample, pauses: pauses)
                } else {
                    cumulativeDistanceMeters = dist
                }
                distanceProvenance = sample.distanceProvenance
            }
            if isRecording && !isPaused {
                let interval = TimeIntervalWindow(start: recordedSamples.first?.timestamp ?? sample.timestamp, end: sample.timestamp)
                let paused = manualPauseIntervals.reduce(0) { $0 + interval.overlapDuration(with: $1) }
                elapsedSeconds = max(elapsedSeconds, interval.duration - paused)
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
            latestSpeedMetersPerSecond = nil
            latestInclinePercent = nil
            guard isRecording else { return }
            isSignalStale = true
            if isRecording && staleStartedAt == nil {
                staleStartedAt = clampedStaleStart(since)
            }
        case .signalResumed(let at):
            isSignalStale = false
            if let start = staleStartedAt {
                staleIntervals.append(TimeIntervalWindow(start: start, end: at))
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
