import Foundation

extension Array where Element == Double {
    var runMean: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}

struct RunSpan: Sendable {
    let start: Date
    let end: Date
    let speed: Double
    let grade: Double?
    var seconds: Double { end.timeIntervalSince(start) }
    var meters: Double { speed * seconds }
}

struct RunData: Sendable {
    let session: MatchedRunSession
    let windows: [TimeIntervalWindow]
    let spans: [RunSpan]
    let hearts: [HeartRateSample]
    let offset: Double

    init(_ session: MatchedRunSession) {
        self.session = session
        let watch = session.healthKitWorkout
        let belt = session.treadmillSession
        let shift = session.matchMetadata?.clockOffsetSeconds ?? 0
        offset = shift
        func shifted(_ window: TimeIntervalWindow) -> TimeIntervalWindow {
            .init(start: window.start.addingTimeInterval(shift), end: window.end.addingTimeInterval(shift))
        }
        let treadmill = belt.map { shifted($0.window) }
        let start = max(watch?.startDate ?? .distantPast, treadmill?.start ?? .distantPast)
        let end = min(watch?.endDate ?? .distantFuture, treadmill?.end ?? .distantFuture)
        var active = session.matchMetadata?.matchedMovingIntervals ?? []
        if active.isEmpty, watch != nil || belt != nil { active = [.init(start: start, end: end)] }
        var ranges: [TimeIntervalWindow] = []
        for window in active.sorted(by: { $0.start < $1.start }) {
            let a = max(start, window.start), b = min(end, window.end)
            guard b > a else { continue }
            if let last = ranges.last, last.end >= a {
                ranges[ranges.count - 1].end = max(last.end, b)
            } else { ranges.append(.init(start: a, end: b)) }
        }
        for gap in (watch?.pauseIntervals ?? []) + (belt?.interruptionIntervals.map(shifted) ?? []) where gap.duration > 0 {
            ranges = ranges.flatMap { range -> [TimeIntervalWindow] in
                guard range.intersects(gap) else { return [range] }
                return [.init(start: range.start, end: gap.start), .init(start: gap.end, end: range.end)].filter { $0.duration > 0 }
            }
        }
        windows = ranges
        hearts = (watch?.heartRateSamples ?? []).filter { sample in
            sample.bpm > 0 && sample.bpm.isFinite && ranges.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
        }.sorted { $0.timestamp < $1.timestamp }
        let samples = (belt?.samples ?? []).sorted { $0.timestamp < $1.timestamp }
        var steps: [RunSpan] = []
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            guard dt > 0, dt <= 5, ![.gap, .stale, .insufficientData].contains(a.qualityFlag),
                  let speed = a.speedMetersPerSecond, speed.isFinite, speed >= 0 else { continue }
            let left = a.timestamp.addingTimeInterval(shift), right = b.timestamp.addingTimeInterval(shift)
            for range in ranges where range.start < right && range.end > left {
                steps.append(.init(start: max(left, range.start), end: min(right, range.end), speed: speed,
                                   grade: a.inclinePercent.flatMap { $0.isFinite ? $0 : nil }))
            }
        }
        spans = steps
    }

    var seconds: Double { windows.reduce(0) { $0 + $1.duration } }
    var whole: Bool {
        guard let a = session.healthKitWorkout, let b = session.treadmillSession else { return true }
        return abs(a.startDate.timeIntervalSince(b.startDate) - offset) < 1 &&
            abs(a.endDate.timeIntervalSince(b.endDate) - offset) < 1 &&
            abs(seconds - a.activeDurationSeconds) < 1 &&
            abs(seconds - (b.window.duration - b.interruptionIntervals.reduce(0) { $0 + $1.duration })) < 1
    }
    var treadmillDistance: Double? {
        guard let belt = session.treadmillSession else { return nil }
        if whole, let total = belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters,
           total > 0, total.isFinite { return total }
        return integratedDistance
    }

    var distance: Double? {
        if whole, let d = session.primaryDistanceMeters?.value, d.isFinite { return d }
        return integratedDistance
    }

    private var integratedDistance: Double? {
        guard seconds > 0, spans.reduce(0, { $0 + $1.seconds }) >= seconds - 0.001 else { return nil }
        let d = spans.reduce(0) { $0 + $1.meters }
        return d > 0 && d.isFinite ? d : nil
    }
    var grade: Double? {
        if let g = session.treadmillSession?.manualEntry?.averageInclinePercent, g.isFinite { return g }
        let known = spans.filter { $0.grade != nil && $0.speed > 0.5 }
        let duration = known.reduce(0) { $0 + $1.seconds }
        return duration > 0 ? known.reduce(0) { $0 + $1.grade! * $1.seconds } / duration : nil
    }
    func groups(steady: Bool = false, confirmed: Bool = false) -> [[RunSpan]] {
        var result: [[RunSpan]] = []
        var group: [RunSpan] = []
        for step in spans {
            if let first = group.first {
                let sameGrade = first.grade.flatMap { a in step.grade.map { abs(a - $0) <= 0.3000001 } } ?? confirmed
                if group.last?.end != step.start || (steady && (!sameGrade || abs(first.speed - step.speed) > 0.1500001)) {
                    result.append(group)
                    group = []
                }
            }
            if !steady || (step.speed > 0.5 && (confirmed || step.grade != nil)) { group.append(step) }
        }
        if !group.isEmpty { result.append(group) }
        return result
    }

    func readings(_ start: Date, _ end: Date) -> ArraySlice<HeartRateSample> {
        func index(_ date: Date) -> Int {
            var low = 0, high = hearts.count
            while low < high {
                let mid = (low + high) / 2
                if hearts[mid].timestamp < date { low = mid + 1 } else { high = mid }
            }
            return low
        }
        return hearts[index(start)..<index(end)]
    }
    func coveredSeconds(_ start: Date, _ end: Date) -> Double {
        var through = start, covered = 0.0
        for sample in readings(start, end) {
            let next = min(end, sample.timestamp.addingTimeInterval(5))
            covered += next.timeIntervalSince(max(through, sample.timestamp))
            through = next
        }
        return covered
    }
    var coverage: Double {
        guard seconds > 0 else { return 0 }
        return windows.reduce(0) { $0 + coveredSeconds($1.start, $1.end) } / seconds
    }
}

public enum WorkoutAnalyzer: Sendable {
    public static func synchronizedTrace(session: MatchedRunSession) -> [SynchronizedTracePoint] {
        let data = RunData(session)
        let start = session.healthKitWorkout?.startDate ?? session.startDate
        let duration = (session.healthKitWorkout?.endDate ?? session.endDate).timeIntervalSince(start)
        guard duration > 0, duration <= 604800 else { return [] }
        var index = 0, window = 0
        return (0..<Int(ceil(duration))).map { id in
            let time = start.addingTimeInterval(Double(id))
            while index < data.spans.count && data.spans[index].end <= time { index += 1 }
            while window < data.windows.count && data.windows[window].end <= time { window += 1 }
            let active = window < data.windows.count && data.windows[window].start <= time
            let step = index < data.spans.count && data.spans[index].start <= time ? data.spans[index] : nil
            let hr = active ? data.readings(max(data.windows[window].start, time.addingTimeInterval(-4)),
                                           time.addingTimeInterval(1)).last?.bpm : nil
            let gap = !active || (session.treadmillSession != nil && step == nil) || (session.healthKitWorkout != nil && hr == nil)
            let cost = step.flatMap { ACSMMetabolicModel.runningVO2(speedMetersPerSecond: $0.speed, inclinePercent: $0.grade) }
            return SynchronizedTracePoint(id: id, elapsedSeconds: Double(id), timestamp: time, heartRateBPM: hr,
                speedMetersPerSecond: step?.speed, inclinePercent: step?.grade, estimatedVO2MLKgMin: cost,
                isGap: gap, qualityFlag: gap ? .gap : session.isDemo ? .syntheticDemo : .good)
        }
    }

    public static func analyze(session: MatchedRunSession, profile: UserPhysiologyProfile = .init()) -> WorkoutAnalysisSnapshot {
        let data = RunData(session)
        let hr = data.hearts.map(\.bpm)
        let duration = session.activeDurationSeconds
        return .init(sessionID: session.id, averageHeartRateBPM: hr.runMean, peakHeartRateBPM: hr.max(),
            averageSpeedMetersPerSecond: duration > 0 ? data.distance.map { $0 / duration } : nil,
            averageInclinePercent: data.grade, heartRateCoverageRatio: data.coverage,
            synchronizedTrace: synchronizedTrace(session: session),
            flatEquivalent: FlatEquivalentPaceEngine.evaluate(session: session),
            vo2Max: VO2MaxEstimator.estimate(session: session, profile: profile),
            cardiacDrift: CardiacDriftAnalyzer.analyze(session: session),
            efficiency: EfficiencyAnalyzer.analyze(session: session),
            biomechanics: BiomechanicsAnalyzer.analyze(session: session),
            intervals: IntervalDetector.detect(session: session),
            lactateThreshold: LactateThresholdEstimator.estimate(session: session),
            deviceAgreement: DeviceAgreementAnalyzer.analyze(session: session))
    }
}
