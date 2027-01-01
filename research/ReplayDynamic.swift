import Foundation
import RunLabCore

struct Trial: Decodable {
    let age: Int
    let peak: Double
    let stages: [[Double]]

    func estimate(ramp: Bool) -> Double? {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let duration = Double(stages.count * 180)
        var workout = HealthKitWorkoutRecord(startDate: start, endDate: start.addingTimeInterval(duration))
        workout.fitnessMachineDurationSeconds = duration
        workout.elevationAscendedMeters = 0
        workout.watchTotalDistanceMeters = stages.reduce(0) { $0 + $1[0] * 180 }
        for (index, stage) in stages.enumerated() {
            let previous = stages[max(0, index - 1)][1]
            for offset in stride(from: 0, to: 180, by: 5) {
                let time = start.addingTimeInterval(Double(index * 180 + offset))
                let blend = ramp ? min(1, Double(offset) / 60) : 1
                workout.heartRateSamples.append(.init(timestamp: time, bpm: previous + blend * (stage[1] - previous)))
                workout.watchDistanceSamples.append(.init(start: time, end: time.addingTimeInterval(5), value: stage[0] * 5))
            }
        }
        return WorkoutAnalyzer.analyze(session: .init(healthKitWorkout: workout),
            profile: .init(ageYears: age), includeTrace: false).vo2Max.value?.vo2MaxMLKgMin
    }
}

let trials = try JSONDecoder().decode([Trial].self, from: FileHandle.standardInput.readDataToEndOfFile())
for teen in [false, true] {
    let group = trials.filter { ($0.age < 18) == teen }
    for ramp in [false, true] {
        let errors = group.compactMap { trial in trial.estimate(ramp: ramp).map { $0 - trial.peak } }
        guard !errors.isEmpty else { fatalError("No estimates") }
        print(teen ? "Under 18" : "Adult", ramp ? "60s ramp" : "Constant", errors.count, "of", group.count,
              "MAE", errors.map(abs).reduce(0,+) / Double(errors.count),
              "bias", errors.reduce(0,+) / Double(errors.count), "within 5", errors.filter { abs($0) <= 5 }.count)
    }
}
