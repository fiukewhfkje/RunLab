import Foundation

public enum IntervalDetector: Sendable {
    private static func bins(_ group: [RunSpan]) -> [RunSpan] {
        var result: [RunSpan] = []
        var start = group[0].start, meters = 0.0, grade: Double? = 0
        for step in group {
            var cursor = step.start
            while cursor < step.end {
                let end = min(start.addingTimeInterval(5), step.end)
                let dt = end.timeIntervalSince(cursor)
                meters += dt * step.speed
                grade = grade.flatMap { sum in step.grade.map { sum + $0 * dt } }
                if end == start.addingTimeInterval(5) || end == group.last!.end {
                    let duration = end.timeIntervalSince(start)
                    result.append(.init(start: start, end: end, speed: meters / duration, grade: grade.map { $0 / duration }))
                    start = end
                    meters = 0
                    grade = 0
                }
                cursor = end
            }
        }
        return result
    }

    public static func detect(session: MatchedRunSession) -> MetricAvailability<IntervalAnalysisResult> {
        let data = RunData(session)
        let groups = data.groups().map(bins)
        let speeds = groups.flatMap { $0.map(\.speed) }.filter { $0 > 1.5 }.sorted()
        let failure = MetricAvailability<IntervalAnalysisResult>.unavailable(
            reason: "Steady run — no repeated speed intervals detected",
            guidance: "Requires two recorded work periods of at least 30 seconds.", methodVersion: MethodVersion.intervalHysteresis)
        guard !speeds.isEmpty else { return failure }
        let baseline = speeds[Int(Double(speeds.count - 1) * 0.30)]
        let entry = max(baseline + 0.45, 1.15 * baseline), exit = baseline + 0.25
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        var intervals: [DetectedInterval] = []
        for group in groups {
            var index = 0
            while index < group.count {
                guard group[index].speed >= entry else { index += 1; continue }
                let first = index
                var dip: Int?
                while index < group.count {
                    if group[index].speed <= exit {
                        if dip == nil { dip = index }
                        if group[index].end.timeIntervalSince(group[dip!].start) >= 15 { break }
                    } else { dip = nil }
                    index += 1
                }
                let limit = dip ?? index
                let work = group[first..<limit]
                let start = group[first].start, end = group[limit - 1].end
                let duration = end.timeIntervalSince(start)
                guard duration >= 30 else { continue }
                let meters = work.reduce(0) { $0 + $1.meters }
                let hr = data.readings(start, end).map(\.bpm)
                let incline = work.allSatisfy { $0.grade != nil } ? work.reduce(0) { $0 + $1.grade! * $1.seconds } / duration : nil
                func recovery(_ seconds: Double) -> Double? {
                    let target = end.addingTimeInterval(seconds)
                    guard group.last!.end >= target,
                          group[limit...].prefix(while: { $0.start < target }).allSatisfy({ $0.speed <= exit }),
                          let initial = data.readings(end.addingTimeInterval(-5), end.addingTimeInterval(0.001)).last else { return nil }
                    let readings = data.readings(initial.timestamp, target.addingTimeInterval(0.001))
                    guard let last = readings.last, abs(target.timeIntervalSince(last.timestamp)) <= 2.5,
                          abs(end.timeIntervalSince(initial.timestamp)) <= 2.5,
                          abs(last.timestamp.timeIntervalSince(initial.timestamp) - seconds) <= 2.5,
                          zip(readings, readings.dropFirst()).allSatisfy({ $1.timestamp.timeIntervalSince($0.timestamp) <= 5 }) else { return nil }
                    return initial.bpm - last.bpm
                }
                intervals.append(.init(id: intervals.count + 1, startOffsetSeconds: start.timeIntervalSince(origin),
                    endOffsetSeconds: end.timeIntervalSince(origin), durationSeconds: duration, distanceMeters: meters,
                    meanSpeedMetersPerSecond: meters / duration, meanInclinePercent: incline, meanHeartRateBPM: hr.runMean,
                    peakHeartRateBPM: hr.max(), heartRateRecovery30sBPM: recovery(30), heartRateRecovery60sBPM: recovery(60)))
            }
        }
        guard intervals.count >= 2 else { return failure }
        return .available(value: .init(intervals: intervals, baselineSpeedMetersPerSecond: baseline,
            meanHRR30sBPM: intervals.compactMap(\.heartRateRecovery30sBPM).runMean,
            meanHRR60sBPM: intervals.compactMap(\.heartRateRecovery60sBPM).runMean),
            provenance: .derived, quality: session.isDemo ? .syntheticDemo : .good, methodVersion: MethodVersion.intervalHysteresis)
    }
}
