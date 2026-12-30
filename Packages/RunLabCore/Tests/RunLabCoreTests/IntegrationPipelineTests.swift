import Foundation
import Testing
@testable import RunLabCore

@Suite("End-to-End Pipeline Integration")
struct IntegrationPipelineTests {
    @Test("FTMS replay -> SessionMatcher -> WorkoutAnalyzer -> LocalSessionStore -> CSV round-trip")
    func fullRealSessionPipeline() async throws {
        let replay = FTMSReplayClient(scenario: .rollingHills, playbackInterval: 0)
        actor Collector {
            var discovered: [DiscoveredTreadmill] = []
            var samples: [TreadmillSample] = []
            func record(_ event: BLEClientEvent) {
                switch event {
                case .discovered(let devices): discovered = devices
                case .sampleReceived(let sample): samples.append(sample)
                default: break
                }
            }
        }
        let collector = Collector()
        let stream = replay.events()
        let consumer = Task {
            for await event in stream {
                await collector.record(event)
            }
        }

        await replay.startScanning(includeAllDevices: false)
        try await Task.sleep(for: .milliseconds(30))
        let device = try #require(await collector.discovered.first)
        await replay.connect(to: device.id)
        try await Task.sleep(for: .milliseconds(80))
        await replay.disconnect()
        consumer.cancel()

        let receivedSamples = await collector.samples
        let treadmillSession = await replay.sessionRecord()
        #expect(!treadmillSession.samples.isEmpty)
        #expect(!receivedSamples.isEmpty)
        #expect(treadmillSession.hasInclineTelemetry)

        let duration = treadmillSession.window.duration
        let hrSamples = stride(from: 0.0, through: duration, by: 5.0).map { offset in
            HeartRateSample(
                timestamp: treadmillSession.startDate.addingTimeInterval(offset),
                bpm: 145 + (offset / max(1, duration)) * 18
            )
        }
        let stepCount = max(1, (duration / 60.0) * 172.0)
        let watchDist = (treadmillSession.totalDistanceMeters ?? 1000) * 0.96
        let hkWorkout = HealthKitWorkoutRecord(
            startDate: treadmillSession.startDate,
            endDate: treadmillSession.endDate,
            indoorClassification: .confirmedIndoor,
            watchTotalDistanceMeters: watchDist,
            heartRateSamples: hrSamples,
            stepCountSamples: [
                QuantityIntervalSample(
                    start: treadmillSession.startDate,
                    end: treadmillSession.endDate,
                    value: stepCount,
                    source: SampleSourceMetadata(sourceName: "Apple Watch", bundleIdentifier: "com.apple.health.workout", isWatch: true)
                )
            ]
        )

        let candidates = SessionMatcher.findMatchCandidates(workout: hkWorkout, treadmillSessions: [treadmillSession])
        let best = try #require(candidates.first)
        #expect(best.overlapRatio > 0.95)

        let matched = SessionMatcher.confirmMatch(workout: hkWorkout, treadmill: treadmillSession)
        #expect(matched.isMatched)
        #expect(matched.matchMetadata?.userConfirmed == true)

        let profile = UserPhysiologyProfile(ageYears: 17)
        let snapshot = WorkoutAnalyzer.analyze(session: matched, profile: profile)
        #expect(snapshot.flatEquivalent.isAvailable)
        #expect((snapshot.flatEquivalent.value?.timeDeltaSeconds ?? 0) < 0)
        #expect(snapshot.deviceAgreement.isAvailable)
        #expect(abs((snapshot.deviceAgreement.value?.signedDisagreementPercent ?? 0) + 4.0) < 0.25)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("runlab-pipeline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalSessionStore(rootDirectory: tempDir)
        // Synthetic replay sessions must be rejected from real disk storage.
        await #expect(throws: LocalStoreError.demoSessionRejected) {
            try await store.saveSession(matched)
        }

        // Convert to a live FTMS capture mode to verify real session persistence + CSV round-trip.
        var liveMatched = matched
        liveMatched.isDemo = false
        liveMatched.treadmillSession?.captureMode = .ftmsLive
        try await store.saveSession(liveMatched)
        let reloaded = try await store.loadAllSessions()
        #expect(reloaded.count == 1)
        #expect(reloaded.first?.id == liveMatched.id)

        let exporter = CSVExporter()
        let csv = exporter.exportSessionCSV(liveMatched, analysis: snapshot)
        let rows = exporter.parseCSV(csv)
        #expect(rows.first == CSVExporter.columns)
        #expect(rows.count > 10)
        #expect(rows.dropFirst().allSatisfy { $0.count == CSVExporter.columns.count })
    }

    @Test("Demo cohort exercises every scientific feature and strictly refuses disk persistence")
    func demoCohortFullPipelineAndIsolation() async throws {
        let referenceDate = Date(timeIntervalSince1970: 1_767_000_000)
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: referenceDate)
        #expect(cohort.sessions.count == 14)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("runlab-demo-iso-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = LocalSessionStore(rootDirectory: tempDir)

        for session in cohort.sessions {
            #expect(session.isDemo)
            await #expect(throws: LocalStoreError.demoSessionRejected) {
                try await store.saveSession(session)
            }
        }
        #expect(try await store.loadAllSessions().isEmpty)

        var analyses: [UUID: WorkoutAnalysisSnapshot] = [:]
        for session in cohort.sessions {
            analyses[session.id] = WorkoutAnalyzer.analyze(session: session, profile: cohort.demoProfile)
        }

        // Verify Rolling Hills 5K produces faster flat-equivalent time
        let rollingHills = try #require(cohort.sessions.first { $0.title.localizedCaseInsensitiveContains("Rolling Hills") })
        let hillsFlat = try #require(analyses[rollingHills.id]?.flatEquivalent.value)
        #expect(hillsFlat.timeDeltaSeconds < -30)
        #expect(hillsFlat.equivalentElevationGainMeters > 30)

        // Verify Missing-Incline run honestly withholds flat-equivalent and VO2
        let missingIncline = try #require(cohort.sessions.first { $0.title.localizedCaseInsensitiveContains("Missing-Incline") || $0.title.localizedCaseInsensitiveContains("Missing Incline") })
        #expect(analyses[missingIncline.id]?.flatEquivalent.isAvailable == false)
        #expect(analyses[missingIncline.id]?.vo2Max.isAvailable == false)

        // Verify BLE Dropout run has gap points in synchronized trace
        let dropoutRun = try #require(cohort.sessions.first { $0.title.localizedCaseInsensitiveContains("Dropout") })
        #expect(analyses[dropoutRun.id]?.synchronizedTrace.contains(where: \.isGap) == true)

        // Verify Device Agreement Summary shows multiple points & negative mean bias
        let agreementSummary = try #require(DeviceAgreementAnalyzer.summarize(sessions: cohort.sessions).value)
        #expect(agreementSummary.points.count >= 6)
        #expect(agreementSummary.meanSignedPercent < 0)

        // Verify Longitudinal VO2 & Race Predictions are available and tagged syntheticDemo
        let pooledVO2 = VO2MaxEstimator.estimateLongitudinal(sessions: cohort.sessions, profile: cohort.demoProfile, referenceDate: referenceDate)
        #expect(pooledVO2.isAvailable)
        #expect(pooledVO2.quality == .syntheticDemo)

        let racePred = RaceTimePredictor.predict(sessions: cohort.sessions, profile: cohort.demoProfile, referenceDate: referenceDate)
        #expect(racePred.isAvailable)
        #expect(racePred.value?.predictions.count == 4)

        // Verify longitudinal CSV export works across entire cohort
        let exporter = CSVExporter()
        let summaryCSV = exporter.exportLongitudinalSummaryCSV(sessions: cohort.sessions, analyses: analyses)
        let parsed = exporter.parseCSV(summaryCSV)
        #expect(parsed.first == CSVExporter.columns)
        #expect(parsed.count > cohort.sessions.count)
    }

    @Test("DublinBenchmarkReference matches verified research/dublin_benchmark_summary.json")
    func dublinBenchmarkReferenceMatchesArtifact() {
        #expect(DublinBenchmarkReference.vo2Models.count == 3)
        #expect(DublinBenchmarkReference.vo2Models[0].sampleCount == 141)
        #expect(abs(DublinBenchmarkReference.vo2Models[0].maeMLKgMin - 5.33) < 0.01)
        #expect(abs(DublinBenchmarkReference.vo2Models[0].mapePercent - 8.20) < 0.01)
        #expect(DublinBenchmarkReference.lactateBenchmarks.count == 3)
        #expect(abs(DublinBenchmarkReference.lactateDetectionRatePercent - 91.1) < 0.1)
    }
}
