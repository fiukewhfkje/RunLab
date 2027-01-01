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
    let pauses: [TimeIntervalWindow]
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
        let manual = SourceDeduplicator.mergedWindows(belt?.manualPauseIntervals ?? [])
        pauses = SourceDeduplicator.mergedWindows((watch?.pauseIntervals ?? []) + manual.map(shifted))
        for gap in pauses + (belt?.interruptionIntervals.map(shifted) ?? []) where gap.duration > 0 {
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
        let resumptions = Set(belt?.interruptionIntervals.map(\.end) ?? [])
        var steps: [RunSpan] = []
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            let between = TimeIntervalWindow(start: a.timestamp, end: b.timestamp)
            guard dt > 0, dt <= 5 || dt - manual.reduce(0, { $0 + $1.overlapDuration(with: between) }) <= 5,
                  a.qualityFlag != .gap || resumptions.contains(a.timestamp), ![.stale, .insufficientData].contains(a.qualityFlag),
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
            abs(seconds - (b.uninterruptedDuration)) < 1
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
    var unobservedSeconds: Double {
        max(0, session.activeDurationSeconds - spans.reduce(0) { $0 + $1.seconds })
    }

    var grade: Double? {
        if let g = session.treadmillSession?.manualEntry?.averageInclinePercent, g.isFinite { return g }
        let known = spans.filter { $0.grade != nil && $0.speed > 0.5 }
        let duration = known.reduce(0) { $0 + $1.seconds }
        if duration > 0 {
            return known.reduce(0) { $0 + $1.grade! * $1.seconds } / duration
        }
        guard session.isIndoorFootWorkout, let watch = session.healthKitWorkout, watch.hasMatchingMachineDuration,
              let elevation = watch.elevationAscendedMeters,
              let meters = watch.watchTotalDistanceMeters else { return nil }
        return FlatEquivalentPaceEngine.inclinePercent(elevationAscendedMeters: elevation, distanceMeters: meters)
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

public struct SegmentAnalysisResult: Codable, Sendable, Equatable {
    public let startOffsetSeconds: Double
    public let endOffsetSeconds: Double
    public let durationSeconds: Double
    public let distanceMeters: Double?
    public let averageSpeedMetersPerSecond: Double?
    public let averageInclinePercent: Double?
    public let flatEquivalentDurationSeconds: Double?
    public let averageHeartRateBPM: Double?
    public let peakHeartRateBPM: Double?
    public let efficiencyMetersPerBeat: Double?
    public let sampleCoverageRatio: Double
    public let hasGap: Bool
    public let provenance: MeasurementProvenance
}

public enum WorkoutHeartRateSource: Sendable, Equatable {
    case watch
    case treadmill
}

public struct WorkoutHeartRateDisplay: Sendable, Equatable {
    public let averageBPM: Double
    public let source: WorkoutHeartRateSource

    public init(averageBPM: Double, source: WorkoutHeartRateSource) {
        self.averageBPM = averageBPM
        self.source = source
    }
}

public enum WorkoutAnalyzer: Sendable {
    public static func displayHeartRate(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot? = nil
    ) -> WorkoutHeartRateDisplay? {
        if let watchBPM = analysis?.averageHeartRateBPM, watchBPM.isFinite, watchBPM > 0 {
            return WorkoutHeartRateDisplay(averageBPM: watchBPM, source: .watch)
        }
        if analysis?.averageHeartRateBPM != nil || analysis == nil, let watch = session.healthKitWorkout {
            if !session.isRun, let summaryBPM = watch.workoutAverageHeartRateBPM, summaryBPM.isFinite, summaryBPM > 0 {
                return WorkoutHeartRateDisplay(averageBPM: summaryBPM, source: .watch)
            }
            if let watchMean = RunData(session).hearts.map(\.bpm).runMean, watchMean.isFinite, watchMean > 0 {
                return WorkoutHeartRateDisplay(averageBPM: watchMean, source: .watch)
            }
        }
        if let treadmillBPM = treadmillAverageHeartRateBPM(session: session) {
            return WorkoutHeartRateDisplay(averageBPM: treadmillBPM, source: .treadmill)
        }
        return nil
    }

    static func treadmillAverageHeartRateBPM(session: MatchedRunSession) -> Double? {
        guard let belt = session.treadmillSession, !belt.samples.isEmpty else { return nil }
        let shift = session.matchMetadata?.clockOffsetSeconds ?? 0
        let manualPauses = SourceDeduplicator.mergedWindows(belt.manualPauseIntervals ?? [])
        let watchPauses = (session.healthKitWorkout?.pauseIntervals ?? []).map {
            TimeIntervalWindow(start: $0.start.addingTimeInterval(-shift), end: $0.end.addingTimeInterval(-shift))
        }
        let pauses = SourceDeduplicator.mergedWindows(manualPauses + watchPauses)
        let interruptions = belt.interruptionIntervals
        let resumptions = Set(interruptions.map(\.end))
        let window = belt.window

        let values = belt.samples.compactMap { sample -> Double? in
            guard let bpm = sample.treadmillHeartRateBPM,
                  bpm.isFinite,
                  bpm >= SourceDeduplicator.minHeartRateBPM,
                  bpm <= SourceDeduplicator.maxHeartRateBPM else {
                return nil
            }
            guard window.start <= sample.timestamp, sample.timestamp <= window.end else {
                return nil
            }
            guard ![.stale, .insufficientData, .paused].contains(sample.qualityFlag) else {
                return nil
            }
            if sample.qualityFlag == .gap && !resumptions.contains(sample.timestamp) {
                return nil
            }
            if pauses.contains(where: { $0.start <= sample.timestamp && sample.timestamp < $0.end }) {
                return nil
            }
            if interruptions.contains(where: { $0.start < sample.timestamp && sample.timestamp < $0.end }) {
                return nil
            }
            return bpm
        }

        return values.runMean
    }

    public static func analyzeSegment(session: MatchedRunSession, startElapsedSeconds: Double,
                                      endElapsedSeconds: Double, profile: UserPhysiologyProfile = .init()) -> SegmentAnalysisResult {
        let data = RunData(session)
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let limit = max(0, (session.healthKitWorkout?.endDate ?? session.endDate).timeIntervalSince(origin))
        let start = startElapsedSeconds.isFinite ? min(limit, max(0, startElapsedSeconds)) : 0
        let end = endElapsedSeconds.isFinite ? max(start, min(limit, endElapsedSeconds)) : start
        let window = TimeIntervalWindow(start: origin.addingTimeInterval(start), end: origin.addingTimeInterval(end))
        let active = SourceDeduplicator.subtractWindows(from: [window], removing: data.pauses)
        let duration = active.reduce(0.0) { $0 + $1.duration }
        var meters = 0.0, speedTime = 0.0, gradeTime = 0.0, gradeSum = 0.0, flat = 0.0
        for span in data.spans where span.end > window.start && span.start < window.end {
            let slice = TimeIntervalWindow(start: max(span.start, window.start), end: min(span.end, window.end))
            speedTime += slice.duration
            meters += span.speed * slice.duration
            if let grade = span.grade {
                gradeTime += slice.duration
                gradeSum += grade * slice.duration
                flat += slice.duration / FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)
            }
        }
        let hasSpeed = session.treadmillSession?.samples.isEmpty == false
        let ranges = hasSpeed ? data.groups().map { TimeIntervalWindow(start: $0[0].start, end: $0.last!.end) } : data.windows
        var covered = 0.0, weightedHR = 0.0
        var peak: Double?
        for range in ranges where range.intersects(window) {
            let left = max(window.start, range.start), right = min(window.end, range.end)
            guard session.healthKitWorkout != nil else {
                covered += right.timeIntervalSince(left)
                continue
            }
            let rates = data.readings(max(range.start, left.addingTimeInterval(-5)), right)
            var next = right
            for rate in rates.reversed() {
                let until = min(next, rate.timestamp.addingTimeInterval(5))
                next = rate.timestamp
                let dt = until.timeIntervalSince(max(left, rate.timestamp))
                guard dt > 0 else { continue }
                covered += dt
                weightedHR += rate.bpm * dt
                peak = max(peak ?? rate.bpm, rate.bpm)
            }
        }
        let ratio = duration > 0 ? min(1, covered / duration) : 0
        let hr = peak != nil ? weightedHR / covered : nil
        let speed = duration > 0 && speedTime >= duration - 0.000001 && speedTime > 0 ? meters / duration : nil
        let watchMetrics = hasSpeed ? nil : session.healthKitWorkout.map {
            SplitCalculator.watchSegmentMetrics($0, activeWindows: active)
        }
        let efficiency = hr.flatMap { bpm in speed.map { $0 * 60 / bpm } }
        return .init(startOffsetSeconds: start, endOffsetSeconds: end, durationSeconds: duration,
                     distanceMeters: speed == nil ? watchMetrics?.meters : meters, averageSpeedMetersPerSecond: speed ?? watchMetrics?.speed,
                     averageInclinePercent: gradeTime > 0 ? gradeSum / gradeTime : nil,
                     flatEquivalentDurationSeconds: session.isIndoorRun && speed != nil && gradeTime >= duration - 0.000001 ? flat : nil,
                     averageHeartRateBPM: hr, peakHeartRateBPM: peak,
                     efficiencyMetersPerBeat: ratio >= 0.7 ? efficiency : nil,
                     sampleCoverageRatio: ratio, hasGap: duration > 0 && ratio < 0.999999, provenance: .derived)
    }

    public static func synchronizedTrace(session: MatchedRunSession) -> [SynchronizedTracePoint] {
        let data = RunData(session)
        let start = session.healthKitWorkout?.startDate ?? session.startDate
        let duration = (session.healthKitWorkout?.endDate ?? session.endDate).timeIntervalSince(start)
        guard duration > 0, duration <= 604800 else { return [] }
        let pauses = data.pauses
        var index = 0, window = 0, pause = 0
        return (0..<Int(ceil(duration))).map { id in
            let time = start.addingTimeInterval(Double(id))
            while index < data.spans.count && data.spans[index].end <= time { index += 1 }
            while window < data.windows.count && data.windows[window].end <= time { window += 1 }
            while pause < pauses.count && pauses[pause].end <= time { pause += 1 }
            let paused = pause < pauses.count && pauses[pause].start <= time
            let active = window < data.windows.count && data.windows[window].start <= time
            let step = active && index < data.spans.count && data.spans[index].start <= time ? data.spans[index] : nil
            let hr = active ? data.readings(max(data.windows[window].start, time.addingTimeInterval(-14)),
                                           time.addingTimeInterval(1)).last?.bpm : nil
            let gap = !active || (session.treadmillSession?.samples.isEmpty == false && step == nil) || (session.healthKitWorkout != nil && hr == nil)
            let cost = session.isIndoorRun ? step.flatMap { ACSMMetabolicModel.runningVO2(speedMetersPerSecond: $0.speed, inclinePercent: $0.grade) } : nil
            return SynchronizedTracePoint(id: id, elapsedSeconds: Double(id), timestamp: time, heartRateBPM: hr,
                speedMetersPerSecond: step?.speed, inclinePercent: step?.grade, estimatedVO2MLKgMin: cost,
                isGap: gap, qualityFlag: paused ? .paused : gap ? .gap : session.isDemo ? .syntheticDemo : .good)
        }
    }

    public static func analyze(session: MatchedRunSession, profile: UserPhysiologyProfile = .init(), includeTrace: Bool = true) -> WorkoutAnalysisSnapshot {
        let data = RunData(session)
        let hr = data.hearts.map(\.bpm)
        let duration = session.activeDurationSeconds
        func indoorOnly<T>(_ version: String) -> MetricAvailability<T> {
            .unavailable(reason: "Requires an indoor run.", guidance: nil, methodVersion: version)
        }
        let rawAverageSpeed: Double?
        if let distance = session.displayDistance?.value, distance.isFinite, duration.isFinite, duration > 0 {
            rawAverageSpeed = distance / duration
        } else if data.seconds.isFinite, data.seconds > 0, let distance = data.distance, distance.isFinite {
            rawAverageSpeed = distance / data.seconds
        } else {
            rawAverageSpeed = nil
        }
        let averageSpeed = rawAverageSpeed.flatMap { $0.isFinite ? $0 : nil }
        let summary = session.isRun ? nil : session.healthKitWorkout
        return .init(sessionID: session.id, averageHeartRateBPM: summary?.workoutAverageHeartRateBPM ?? hr.runMean,
            peakHeartRateBPM: summary?.workoutPeakHeartRateBPM ?? hr.max(),
            averageSpeedMetersPerSecond: averageSpeed,
            averageInclinePercent: data.grade, heartRateCoverageRatio: data.coverage,
            synchronizedTrace: includeTrace ? synchronizedTrace(session: session) : [],
            flatEquivalent: FlatEquivalentPaceEngine.evaluate(session: session),
            vo2Max: VO2MaxEstimator.displayEstimate(data: data, profile: profile),
            cardiacDrift: session.isIndoorRun ? CardiacDriftAnalyzer.analyze(session: session) : indoorOnly(MethodVersion.cardiacDriftHalfMedian),
            efficiency: session.isIndoorRun ? EfficiencyAnalyzer.analyze(session: session) : indoorOnly(MethodVersion.efficiencyMetersPerBeat),
            biomechanics: session.activity.isFootActivity ? BiomechanicsAnalyzer.analyze(session: session) : indoorOnly(MethodVersion.biomechanicsSingleSource),
            intervals: session.isIndoorRun ? IntervalDetector.detect(session: session) : indoorOnly(MethodVersion.intervalHysteresis),
            lactateThreshold: session.isIndoorRun ? LactateThresholdEstimator.estimate(session: session) : indoorOnly(MethodVersion.lactateThresholdDeflection),
            deviceAgreement: session.isIndoorRun ? DeviceAgreementAnalyzer.analyze(session: session) : indoorOnly(MethodVersion.deviceAgreementBlandAltman))
    }
}
