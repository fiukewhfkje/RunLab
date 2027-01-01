import Foundation
import RunLabCore

enum ReplayError: Error {
    case expectedSeparateWatchAndTreadmillRecords
    case expectedContinuousOverlappingRun
}

let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .custom { decoder in
    let text = try decoder.singleValueContainer().decode(String.self)
    return try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
}
let records = try CommandLine.arguments.dropFirst().map {
    try decoder.decode(MatchedRunSession.self, from: Data(contentsOf: URL(fileURLWithPath: $0)))
}
guard records.count == 2,
      let watch = records.first(where: { $0.healthKitWorkout != nil && $0.treadmillSession == nil }),
      var workout = watch.healthKitWorkout,
      let belt = records.first(where: { $0.healthKitWorkout == nil })?.treadmillSession
else { throw ReplayError.expectedSeparateWatchAndTreadmillRecords }

let samples = workout.watchDistanceSamples.sorted { $0.start < $1.start }
guard watch.isIndoorRun, workout.pauseIntervals.isEmpty, belt.interruptionIntervals.isEmpty,
      belt.manualPauseIntervals?.isEmpty != false, workout.watchRunningSpeedSamples.isEmpty,
      let first = samples.first, let last = samples.last, last.end <= belt.endDate,
      abs(first.start.timeIntervalSince(belt.startDate)) < 1,
      samples.allSatisfy({ $0.duration > 0 && $0.duration < 2 && $0.value >= 0 }),
      zip(samples, samples.dropFirst()).allSatisfy({ abs($1.start.timeIntervalSince($0.end)) < 0.1 })
else { throw ReplayError.expectedContinuousOverlappingRun }

workout.startDate = max(belt.startDate, first.start)
workout.endDate = last.end
workout.activeDurationSeconds = workout.endDate.timeIntervalSince(workout.startDate)
let paired = SessionMatcher.confirmMatch(workout: workout, treadmill: belt)
for width in [0, 1, 5, 10, 30] {
    var session = watch
    if width == 0 {
        session = paired
    } else {
        workout.watchDistanceSamples = stride(from: 0, to: samples.count, by: width).map { i in
            let j = min(samples.count, i + width)
            return QuantityIntervalSample(start: samples[i].start, end: samples[j - 1].end,
                                          value: samples[i..<j].reduce(0) { $0 + $1.value })
        }
        session.healthKitWorkout = workout
    }
    let label = width == 0 ? "Belt" : "Watch x\(width)"
    for maximum in [190.0, 200, 210] {
        let profile = UserPhysiologyProfile(customMaxHeartRateBPM: maximum, restingHeartRateBPM: 60)
        switch VO2MaxEstimator.estimateSingleRun(session: session, profile: profile) {
        case .available(let value, _, _, let method, _):
            print(label, maximum, method, value.vo2MaxMLKgMin)
        case .unavailable(let reason, _, _):
            print(label, maximum, reason)
        }
    }
}
