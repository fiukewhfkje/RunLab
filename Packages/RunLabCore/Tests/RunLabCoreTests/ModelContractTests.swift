import Testing
import Foundation
@testable import RunLabCore

@Suite("Wave 0 Core Model Contracts")
struct ModelContractTests {
    @Test("Tanaka HRmax resolves cleanly and flags teen exploratory status")
    func tanakaResolution() {
        let teen = UserPhysiologyProfile(ageYears: 16)
        let resolved = teen.resolvedMaxHeartRate()
        #expect(resolved != nil)
        #expect(abs((resolved?.bpm ?? 0) - 196.8) < 1e-6)
        #expect(resolved?.isTeen == true)

        let custom = UserPhysiologyProfile(ageYears: 16, customMaxHeartRateBPM: 202)
        let resolvedCustom = custom.resolvedMaxHeartRate()
        #expect(resolvedCustom?.bpm == 202)
        #expect(resolvedCustom?.sourceDescription == "User-entered HRmax")
    }

    @Test("Unit formatting handles imperial and metric accurately")
    func formattingAccuracy() {
        #expect(RunLabFormatting.formatDistance(meters: 5000, units: .metric) == "5.00 km")
        #expect(RunLabFormatting.formatDistance(meters: 1609.344, units: .imperial) == "1.00 mi")
        #expect(RunLabFormatting.formatWorkoutTime(12629.9) == "3:30:29")
        #expect(RunLabFormatting.formatDuration(seconds: 1548) == "25:48")
        #expect(RunLabFormatting.formatSignedDurationDelta(seconds: -102) == "−1:42")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1609.344 / 480.0, units: .imperial) == "8:00/mi")
    }

    @Test("The same treadmill run displays consistent speed, pace and elevation in either system")
    func treadmillUnits() {
        let speed = RunLabFormatting.metersPerMile / 600
        #expect(RunLabFormatting.formatSpeed(metersPerSecond: speed, units: .imperial) == "6.0 mph")
        #expect(RunLabFormatting.formatSpeed(metersPerSecond: speed, units: .metric) == "9.7 km/h")
        #expect(RunLabFormatting.formatPace(metersPerSecond: speed, units: .imperial) == "10:00/mi")
        #expect(RunLabFormatting.formatPace(metersPerSecond: speed, units: .metric) == "6:13/km")
        #expect(RunLabFormatting.formatElevation(meters: 30.48, units: .imperial) == "100 ft")
        #expect(RunLabFormatting.formatElevation(meters: 30.48, units: .metric) == "30 m")
    }

    @Test("MatchedRunSession preserves primary distance provenance precedence")
    func primaryDistancePrecedence() {
        let now = Date()
        let hk = HealthKitWorkoutRecord(
            startDate: now,
            endDate: now.addingTimeInterval(1800),
            watchTotalDistanceMeters: 4800
        )
        let tm = TreadmillSessionRecord(
            startDate: now,
            endDate: now.addingTimeInterval(1800),
            captureMode: .ftmsLive,
            totalDistanceMeters: 5000,
            totalDistanceProvenance: .treadmillMeasured
        )
        let session = MatchedRunSession(healthKitWorkout: hk, treadmillSession: tm)
        #expect(session.primaryDistanceMeters?.value == 5000)
        #expect(session.primaryDistanceMeters?.provenance == .treadmillMeasured)
    }
}
