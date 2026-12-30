import Testing
import Foundation
@testable import RunLabCore

@Suite("HealthKit Workout Energy Model Contracts")
struct WorkoutEnergyModelTests {
    @Test("Default initialization leaves energy fields nil")
    func defaultsAreNil() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let workout = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1800)
        )

        #expect(workout.activeKilocalories == nil)
        #expect(workout.totalKilocalories == nil)
    }

    @Test("Active and total kilocalories round-trip via Codable")
    func codableRoundTrip() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let both = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            activeKilocalories: 342.5,
            totalKilocalories: 398.2,
            cardioRecoveryBPM: 28
        )
        let decodedBoth = try decoder.decode(HealthKitWorkoutRecord.self, from: encoder.encode(both))
        #expect(decodedBoth.activeKilocalories == 342.5)
        #expect(decodedBoth.totalKilocalories == 398.2)
        #expect(decodedBoth.cardioRecoveryBPM == 28)

        let activeOnly = HealthKitWorkoutRecord(
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            activeKilocalories: 280.0,
            totalKilocalories: nil
        )
        let decodedActiveOnly = try decoder.decode(HealthKitWorkoutRecord.self, from: encoder.encode(activeOnly))
        #expect(decodedActiveOnly.activeKilocalories == 280.0)
        #expect(decodedActiveOnly.totalKilocalories == nil)
    }

    @Test("Legacy MatchedRunSession containing workout without energy keys decodes cleanly")
    func legacyMatchedSessionCompatibility() throws {
        let sessionID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let workoutID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let legacySessionJSON = """
        {
          "id": "\(sessionID.uuidString)",
          "title": "Indoor Run",
          "healthKitWorkout": {
            "id": "\(workoutID.uuidString)",
            "startDate": "2026-01-15T14:00:00Z",
            "endDate": "2026-01-15T14:30:00Z",
            "activeDurationSeconds": 1800,
            "indoorClassification": "confirmedIndoor",
            "source": {
              "sourceName": "Apple Watch",
              "bundleIdentifier": "com.apple.health.workout",
              "deviceModel": "Watch",
              "isWatch": true
            },
            "pauseIntervals": [],
            "watchDistanceSamples": [],
            "heartRateSamples": [],
            "stepCountSamples": [],
            "watchStrideLengthSamples": [],
            "watchRunningSpeedSamples": [],
            "watchGroundContactTimeSamples": [],
            "lastSyncedAt": "2026-01-15T14:31:00Z"
          },
          "isDemo": false,
          "createdAt": "2026-01-15T14:31:00Z",
          "updatedAt": "2026-01-15T14:31:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(MatchedRunSession.self, from: Data(legacySessionJSON.utf8))

        #expect(decoded.id == sessionID)
        #expect(decoded.healthKitWorkout?.id == workoutID)
        #expect(decoded.healthKitWorkout?.activeKilocalories == nil)
        #expect(decoded.healthKitWorkout?.totalKilocalories == nil)
        #expect(decoded.healthKitWorkout?.cardioRecoveryBPM == nil)

        var refreshed = try #require(decoded.healthKitWorkout)
        refreshed.activeKilocalories = 265
        refreshed.totalKilocalories = 312
        refreshed.cardioRecoveryBPM = 28
        let delta = HealthSyncDelta(addedOrUpdatedWorkouts: [refreshed])
        let backfill = HealthSyncCoordinator.reconcile(existingSessions: [decoded], delta: delta)
        let retry = HealthSyncCoordinator.reconcile(existingSessions: backfill.sessions, delta: delta)
        #expect(retry.sessions.map(\.id) == [sessionID])
        #expect(retry.sessions.first?.healthKitWorkout?.activeKilocalories == 265)
        #expect(retry.sessions.first?.healthKitWorkout?.totalKilocalories == 312)
        #expect(retry.sessions.first?.healthKitWorkout?.cardioRecoveryBPM == 28)
    }
}
