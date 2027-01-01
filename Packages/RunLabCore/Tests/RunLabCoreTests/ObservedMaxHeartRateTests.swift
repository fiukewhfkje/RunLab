import Foundation
import Testing
@testable import RunLabCore

@Suite("Observed max heart rate suggestion")
struct ObservedMaxHeartRateTests {
    private let base = Date(timeIntervalSince1970: 1_767_200_000)

    private func makeSession(
        bpmValues: [Double],
        stepSeconds: TimeInterval = 5,
        cadenceSPM: Double? = nil,
        pauseRange: ClosedRange<Int>? = nil
    ) -> MatchedRunSession {
        let end = base.addingTimeInterval(TimeInterval(max(60, bpmValues.count * Int(stepSeconds))))
        let source = SampleSourceMetadata(sourceName: "Watch", bundleIdentifier: "com.apple.health", isWatch: true)
        var hrSamples: [HeartRateSample] = []
        for (i, bpm) in bpmValues.enumerated() {
            hrSamples.append(HeartRateSample(timestamp: base.addingTimeInterval(TimeInterval(i) * stepSeconds), bpm: bpm))
        }
        var pauses: [TimeIntervalWindow] = []
        if let pauseRange {
            pauses.append(TimeIntervalWindow(
                start: base.addingTimeInterval(TimeInterval(pauseRange.lowerBound) * stepSeconds),
                end: base.addingTimeInterval(TimeInterval(pauseRange.upperBound + 1) * stepSeconds)
            ))
        }
        var steps: [QuantityIntervalSample] = []
        if let cadenceSPM {
            let totalMinutes = end.timeIntervalSince(base) / 60.0
            steps.append(QuantityIntervalSample(start: base, end: end, value: cadenceSPM * totalMinutes, source: source))
        }
        let workout = HealthKitWorkoutRecord(
            startDate: base,
            endDate: end,
            activeDurationSeconds: end.timeIntervalSince(base),
            source: source,
            pauseIntervals: pauses,
            heartRateSamples: hrSamples,
            stepCountSamples: steps
        )
        return MatchedRunSession(healthKitWorkout: workout)
    }

    @Test func sustainedPeakAboveBaselineSuggestsAndSingleSpikeDoesNot() {
        let profile = UserPhysiologyProfile(ageYears: 20)
        let spikeOnly = makeSession(bpmValues: [155, 160, 205, 162, 160, 158])
        #expect(ObservedMaxHeartRateDetector.suggest(sessions: [spikeOnly], profile: profile) == nil)

        let sustained = makeSession(bpmValues: [165, 198, 199, 200, 199, 170])
        let suggestion = ObservedMaxHeartRateDetector.suggest(sessions: [sustained], profile: profile)
        #expect(suggestion?.bpm == 198)
        #expect((suggestion?.sustainedSeconds ?? 0) >= 15)
    }

    @Test func rejectsCadenceLockAndPausedSamples() {
        let profile = UserPhysiologyProfile(ageYears: 20)
        let locked = makeSession(bpmValues: [198, 199, 198, 199, 198], cadenceSPM: 198)
        #expect(ObservedMaxHeartRateDetector.suggest(sessions: [locked], profile: profile) == nil)

        let paused = makeSession(bpmValues: [199, 199, 199, 199, 199], pauseRange: 0...4)
        #expect(ObservedMaxHeartRateDetector.suggest(sessions: [paused], profile: profile) == nil)
    }

    @MainActor
    @Test func dismissAndAcceptUpdateStateAndDecodeLegacyPreferences() async throws {
        let legacyJSON = #"{"units":"imperial","appearance":"dark","isDemoModeEnabled":false,"healthHistoryBackfillVersion":1,"profile":{"ageYears":20}}"#
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyJSON.utf8))
        #expect(decoded.dismissedObservedMaxHRBPM == nil)

        let session = makeSession(bpmValues: [198, 199, 200, 199, 198])
        let store = MockSessionStore(sessions: [session])
        try await store.savePreferences(decoded)
        let app = RunLabAppStore(store: store, healthService: MockHealthKitService(delta: .init()))
        await app.bootstrap()
        #expect(app.observedMaxHeartRateSuggestion?.bpm == 198)

        await app.dismissObservedMaxHeartRate(198)
        #expect(app.observedMaxHeartRateSuggestion == nil)

        let higher = makeSession(bpmValues: [202, 203, 203, 202, 202])
        #expect(ObservedMaxHeartRateDetector.suggest(sessions: [higher], profile: app.preferences.profile, dismissedBPM: 198)?.bpm == 202)

        #expect(await app.acceptObservedMaxHeartRate(202))
        #expect(app.preferences.profile.customMaxHeartRateBPM == 202)
        #expect(app.observedMaxHeartRateSuggestion == nil)
    }
}
