import Foundation
import Testing
@testable import RunLabCore

private actor MockHealthService: HealthKitServiceProtocol {
    nonisolated let isHealthDataAvailable: Bool
    var authResult: HealthAuthorizationState = .requested
    var deltaToReturn: HealthSyncDelta = HealthSyncDelta()
    var refreshedWorkouts: [HealthKitWorkoutRecord] = []

    init(available: Bool = true) {
        self.isHealthDataAvailable = available
    }

    func configure(delta: HealthSyncDelta, refreshed: [HealthKitWorkoutRecord] = []) {
        self.deltaToReturn = delta
        self.refreshedWorkouts = refreshed
    }

    func requestReadAuthorization() async throws -> HealthAuthorizationState {
        authResult
    }

    func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        deltaToReturn
    }

    func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] {
        refreshedWorkouts.filter { workoutIDs.contains($0.id) }
    }

    func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] {
        Array(deltaToReturn.outdoorVO2MaxSamples.prefix(limit))
    }

}

private final class IdleBLEClient: TreadmillBLEClientProtocol, @unchecked Sendable {
    private let stream: AsyncStream<BLEClientEvent>
    private let continuation: AsyncStream<BLEClientEvent>.Continuation

    init() {
        var cont: AsyncStream<BLEClientEvent>.Continuation!
        self.stream = AsyncStream { cont = $0 }
        self.continuation = cont
    }

    func emit(_ event: BLEClientEvent) {
        continuation.yield(event)
    }

    func events() -> AsyncStream<BLEClientEvent> { stream }
    func startScanning() async { continuation.yield(.stateChanged(.scanning)) }
    func stopScanning() async { continuation.yield(.stateChanged(.idle)) }
    func connect(to deviceID: UUID) async { continuation.yield(.stateChanged(.connected(deviceName: "BowFlex T6"))) }
    func disconnect() async { continuation.yield(.stateChanged(.disconnected(reason: nil))) }
}

@Suite("ViewModels & App State")
struct ViewModelTests {
    let fixedNow = Date(timeIntervalSince1970: 1_767_000_000)

    @MainActor
    @Test func watchWalkMergesOnceInEitherSyncOrder() async throws {
        for watchFirst in [true, false] {
            let store = MockSessionStore()
            let health = MockHealthService()
            let app = RunLabAppStore(store: store, healthService: health, nowProvider: { [fixedNow] in fixedNow })
            let start = fixedNow.addingTimeInterval(-1800)
            var walk = HealthKitWorkoutRecord(startDate: start, endDate: fixedNow, watchTotalDistanceMeters: 3200)
            walk.activity = .walking
            await health.configure(delta: HealthSyncDelta(addedOrUpdatedWorkouts: [walk]))
            await app.bootstrap()
            if watchFirst { await app.requestHealthAccessAndSync() }
            let record = TreadmillSessionRecord(startDate: start, endDate: fixedNow, captureMode: .ftmsLive, totalDistanceMeters: 3250)
            _ = try await app.saveRecordedTreadmillSession(record)
            await app.requestHealthAccessAndSync()
            _ = try await app.saveRecordedTreadmillSession(record)
            let linked = try #require(app.realSessions.first)
            #expect(app.realSessions.count == 1)
            #expect(linked.isMatched && linked.activity == .walking)
            #expect(linked.matchMetadata?.userConfirmed == false)
            #expect(linked.primaryDistanceMeters?.value == 3250)
            #expect(app.runningStats.totalRuns == 0)
            #expect(try await store.loadAllSessions().count == 1)
        }
    }

    @MainActor
    @Test func manualMatchRequiresSharedMovingTimeAfterOffset() async throws {
        let start = fixedNow.addingTimeInterval(-1800)
        let watch = MatchedRunSession(healthKitWorkout: .init(
            startDate: start, endDate: fixedNow,
            pauseIntervals: [.init(start: start, end: start.addingTimeInterval(300))]
        ))
        let belt = MatchedRunSession(treadmillSession: .init(
            startDate: start, endDate: start.addingTimeInterval(300), captureMode: .ftmsLive
        ))
        let store = MockSessionStore(sessions: [watch, belt])
        let app = RunLabAppStore(store: store, healthService: MockHealthService())
        await app.bootstrap()
        await #expect(throws: LocalStoreError.self) {
            _ = try await app.confirmSessionMatch(workoutSessionID: watch.id, treadmillSessionID: belt.id)
        }
        #expect(try await store.loadAllSessions().count == 2)
        let merged = try await app.confirmSessionMatch(workoutSessionID: watch.id, treadmillSessionID: belt.id,
                                                       clockOffsetSeconds: 5)
        #expect(merged.matchMetadata?.matchedMovingIntervals.first?.duration == 5)
    }

    @MainActor
    @Test func overlappingWatchWorkoutsRequireManualSelection() async throws {
        let health = MockHealthService()
        let app = RunLabAppStore(store: MockSessionStore(), healthService: health)
        let start = fixedNow.addingTimeInterval(-1800)
        var walk = HealthKitWorkoutRecord(startDate: start, endDate: fixedNow)
        walk.activity = .walking
        var other = walk
        other.id = UUID()
        await health.configure(delta: HealthSyncDelta(addedOrUpdatedWorkouts: [walk, other]))
        await app.bootstrap()
        await app.requestHealthAccessAndSync()
        let belt = try await app.saveRecordedTreadmillSession(.init(startDate: start, endDate: fixedNow, captureMode: .ftmsLive))
        #expect(app.matchCandidates(for: belt).count == 2)
        #expect(app.realSessions.allSatisfy { !$0.isMatched })
    }

    @MainActor
    @Test("Demo mode toggles cleanly, exposes 15 runs with analytics, and never writes demo sessions to disk")
    func demoModeIsolationInAppStore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("runlab-vm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let localStore = LocalSessionStore(rootDirectory: dir)
        let health = MockHealthService(available: true)
        let appStore = RunLabAppStore(store: localStore, healthService: health, nowProvider: { [fixedNow] in fixedNow })

        await appStore.bootstrap()
        #expect(appStore.hasLoaded)
        #expect(appStore.activeSessions.isEmpty)
        #expect(!appStore.isDemoMode)

        await appStore.toggleDemoMode(true)
        #expect(appStore.isDemoMode)
        #expect(appStore.activeSessions.count == 18)
        #expect(appStore.runningSessions.count == 15)
        for session in appStore.activeSessions where !session.isIndoorRun {
            let analysis = try #require(appStore.analysis(for: session.id))
            #expect(analysis.averageHeartRateBPM != nil)
            #expect(!analysis.synchronizedTrace.isEmpty)
            #expect(!analysis.flatEquivalent.isAvailable)
            #expect(!appStore.effectiveVO2Max(for: session.id).isAvailable)
            #expect(analysis.synchronizedTrace.allSatisfy { $0.estimatedVO2MLKgMin == nil })
        }
        #expect(appStore.longitudinalVO2Max.isAvailable)
        #expect(appStore.racePredictions.isAvailable)
        #expect(appStore.deviceAgreementSummary.isAvailable)
        #expect(appStore.runningStats.totalRuns == 15)
        appStore.runScope = .indoor
        #expect(appStore.runningStats.totalRuns == 14)
        #expect(!appStore.runningStats.personalRecords.isEmpty)

        // Real disk store MUST still contain 0 sessions!
        let persisted = try await localStore.loadAllSessions()
        #expect(persisted.isEmpty)

        // Exiting demo mode returns immediately to real (empty) state
        await appStore.toggleDemoMode(false)
        #expect(!appStore.isDemoMode)
        #expect(appStore.activeSessions.isEmpty)
    }

    @MainActor
    @Test("HealthKit sync, manual console entry, matching, deletion, and CSV export work end-to-end")
    func realWorkflowLifecycle() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("runlab-vm-real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let localStore = LocalSessionStore(rootDirectory: dir)
        let health = MockHealthService(available: true)

        let workoutStart = fixedNow.addingTimeInterval(-3600)
        let workoutEnd = workoutStart.addingTimeInterval(1800)
        let hr = stride(from: 0.0, through: 1800.0, by: 5.0).map {
            HeartRateSample(timestamp: workoutStart.addingTimeInterval($0), bpm: 148 + $0 / 300.0)
        }
        let hkWorkout = HealthKitWorkoutRecord(
            startDate: workoutStart,
            endDate: workoutEnd,
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: 4800,
            heartRateSamples: hr
        )
        await health.configure(delta: HealthSyncDelta(
            addedOrUpdatedWorkouts: [hkWorkout],
            outdoorVO2MaxSamples: [OutdoorVO2MaxSample(date: workoutStart, vo2MaxMLKgMin: 49.2)],
            detectedAgeYears: 17,
            syncedAt: fixedNow
        ))

        let appStore = RunLabAppStore(store: localStore, healthService: health, nowProvider: { [fixedNow] in fixedNow })
        await appStore.bootstrap()
        await appStore.requestHealthAccessAndSync()

        #expect(appStore.healthAuthState == .requested)
        #expect(appStore.realSessions.count == 1)
        #expect(appStore.preferences.profile.ageYears == 17)
        #expect(appStore.activeOutdoorVO2Samples.count == 1)

        let importedID = try #require(appStore.realSessions.first?.id)

        // Attach manual console entry (5.00 km at 2% grade)
        let entry = ManualConsoleEntry(
            totalDistanceMeters: 5000,
            averageInclinePercent: 2.0,
            isConfirmedConstantWorkload: true,
            machineLabel: "BowFlex T6",
            fanOn: true,
            railUseNoted: false,
            enteredAt: fixedNow
        )
        let updated = try await appStore.saveManualConsoleEntry(
            forSessionID: importedID,
            title: "Evening Tempo",
            startDate: workoutStart,
            durationSeconds: 1800,
            entry: entry,
            notes: "Felt smooth"
        )
        #expect(updated.isMatched)
        let preserved = try await appStore.saveManualConsoleEntry(
            forSessionID: importedID, title: updated.title, startDate: workoutStart, durationSeconds: 1800, entry: entry
        )
        #expect(preserved.notes == "Felt smooth")
        let cleared = try await appStore.saveManualConsoleEntry(
            forSessionID: importedID, title: updated.title, startDate: workoutStart, durationSeconds: 1800, entry: entry, notes: ""
        )
        #expect(cleared.notes == nil)
        let analysis = try #require(appStore.analysis(for: importedID))
        #expect(analysis.flatEquivalent.isAvailable)
        #expect(analysis.deviceAgreement.isAvailable)
        #expect(abs((analysis.deviceAgreement.value?.signedDisagreementPercent ?? 0) + 4.0) < 0.01)

        // Export CSV and clean up
        let csvURL = try appStore.exportSessionCSVFile(sessionID: importedID)
        let csvText = try String(contentsOf: csvURL, encoding: .utf8)
        #expect(csvText.contains(CSVExporter.schemaHeader))
        appStore.cleanupExportFile(at: csvURL)
        #expect(!FileManager.default.fileExists(atPath: csvURL.path))

        // Delete real session cleanly
        try await appStore.deleteSession(id: importedID)
        #expect(appStore.realSessions.isEmpty)
    }

    @Test("Scan prioritizes likely treadmills and FTMS, with stable ties and readable unnamed devices")
    func treadmillScanOrder() {
        let t6 = DiscoveredTreadmill(id: UUID(), name: "BowFlex T6", rssi: -88, advertisesFTMS: false)
        let ftms = DiscoveredTreadmill(id: UUID(), name: nil, rssi: -70, advertisesFTMS: true)
        let nearby = DiscoveredTreadmill(id: UUID(), name: "Speaker", rssi: -20, advertisesFTMS: false)
        var other = nearby
        other.id = UUID()
        let unnamed = DiscoveredTreadmill(id: UUID(), name: "  ", rssi: -10, advertisesFTMS: false)
        let devices = [unnamed, nearby, ftms, other, t6]
        let ranked = devices.sorted(by: DiscoveredTreadmill.scanOrder)
        #expect(Array(ranked.prefix(2)) == [t6, ftms])
        #expect(ranked.last == unnamed)
        #expect(unnamed.name.contains(unnamed.id.uuidString.prefix(4)))
        #expect(devices.reversed().sorted(by: DiscoveredTreadmill.scanOrder) == ranked)
    }

    @MainActor
    @Test("TreadmillCaptureViewModel handles live FTMS events, pause/resume, and isolated synthetic replay")
    func captureViewModelLiveAndReplay() async throws {
        let ble = IdleBLEClient()
        let vm = TreadmillCaptureViewModel(liveClient: ble)

        await vm.startScanning()
        try await Task.sleep(for: .milliseconds(20))
        #expect(vm.connectionState == .scanning)

        let dev = DiscoveredTreadmill(id: UUID(), name: "BowFlex T6", rssi: -52, advertisesFTMS: true)
        ble.emit(.discovered([dev]))
        try await Task.sleep(for: .milliseconds(20))
        #expect(vm.discoveredDevices.count == 1)

        await vm.connect(to: dev)
        try await Task.sleep(for: .milliseconds(20))
        #expect(vm.isConnected)

        vm.startRecording()
        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow,
            elapsedMonotonicSeconds: 1,
            speedMetersPerSecond: 2.8,
            inclinePercent: 1.5,
            cumulativeDistanceMeters: 2.8
        )))
        ble.emit(.sampleReceived(TreadmillSample(
            timestamp: fixedNow.addingTimeInterval(2),
            elapsedMonotonicSeconds: 3,
            speedMetersPerSecond: 2.8,
            inclinePercent: 1.5,
            cumulativeDistanceMeters: 8.4
        )))
        try await Task.sleep(for: .milliseconds(30))
        #expect(vm.recordedSampleCount == 2)
        #expect(vm.latestSpeedMetersPerSecond == 2.8)
        #expect(vm.latestInclinePercent == 1.5)

        let finalized = try #require(await vm.stopAndFinalize(machineLabel: "BowFlex T6"))
        #expect(finalized.captureMode == .ftmsLive)
        #expect(finalized.samples.count == 2)
        #expect(finalized.samples.first?.cumulativeDistanceMeters == 0)
        #expect(abs((finalized.totalDistanceMeters ?? 0) - 5.6) < 1e-9)

        // Synthetic replay runs in isolated mode and finalizes as .syntheticDemo
        await vm.startReplay(scenario: .splitPacketsBowFlexStyle, playbackInterval: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(vm.isReplayMode)
        #expect(vm.packetCount > 0)
        let replayRecord = try #require(await vm.stopAndFinalize())
        #expect(replayRecord.captureMode == .syntheticDemo)
        await vm.stopReplay()
        #expect(!vm.isReplayMode)
    }

    @MainActor
    @Test("TreadmillCaptureViewModel clears list on stopScanning and auto-connects single or preferred treadmill")
    func captureViewModelScanClearAndAutoConnect() async throws {
        let ble = IdleBLEClient()
        let vm = TreadmillCaptureViewModel(liveClient: ble)

        func waitForConnection() async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while !vm.isConnected && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        // Single nearby treadmill auto-connects cleanly
        await vm.startScanning(preferredDeviceName: nil, autoConnect: true, autoConnectDelaySeconds: 0.03)
        try await Task.sleep(for: .milliseconds(15))
        let bowflex = DiscoveredTreadmill(id: UUID(), name: "BowFlex T6", rssi: -50, advertisesFTMS: true)
        ble.emit(.discovered([bowflex]))
        try await waitForConnection()
        #expect(vm.isConnected)
        #expect(vm.connectedDeviceName == "BowFlex T6")
        #expect(vm.discoveredDevices.isEmpty)

        await vm.disconnect()
        try await Task.sleep(for: .milliseconds(15))

        // Multiple treadmills stay listed (no guessing) and stopScanning clears the list
        await vm.startScanning(preferredDeviceName: nil, autoConnect: true, autoConnectDelaySeconds: 0.03)
        try await Task.sleep(for: .milliseconds(15))
        let other = DiscoveredTreadmill(id: UUID(), name: "Horizon T101", rssi: -62, advertisesFTMS: true)
        ble.emit(.discovered([bowflex, other]))
        try await Task.sleep(for: .milliseconds(60))
        #expect(!vm.isConnected)
        #expect(vm.discoveredDevices.count == 2)

        await vm.stopScanning()
        #expect(vm.discoveredDevices.isEmpty)

        // Saved preferred treadmill auto-connects immediately even when another treadmill is present
        await vm.startScanning(preferredDeviceName: "BowFlex T6", autoConnect: true, autoConnectDelaySeconds: 1.0)
        try await Task.sleep(for: .milliseconds(15))
        ble.emit(.discovered([other, bowflex]))
        try await waitForConnection()
        #expect(vm.isConnected)
        #expect(vm.connectedDeviceName == "BowFlex T6")
    }
}
