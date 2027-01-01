import Charts
import RunLabCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum WorkoutTelemetryFormatting {
    enum SpeedDisplayMode {
        case pace
        case speed
        case swimPace100
        case rowingSplit
    }

    static func speedDisplayMode(for activity: WorkoutActivity) -> SpeedDisplayMode {
        switch activity {
        case .running, .walking, .hiking: .pace
        case .other("Rowing"): .rowingSplit
        case .cycling, .other: .speed
        case .swimming: .swimPace100
        }
    }

    static func formatDistance(meters: Double, activity: WorkoutActivity, units: UnitPreference) -> String {
        if activity == .swimming || activity == .other("Rowing") {
            if activity == .swimming && units == .imperial {
                let yards = (meters / 0.9144).rounded()
                return "\(yards.formatted(.number.precision(.fractionLength(0)))) yd"
            }
            return "\(meters.rounded().formatted(.number.precision(.fractionLength(0)))) m"
        }
        return RunLabFormatting.formatDistance(meters: meters, units: units)
    }

    static func formatPaceComponents(
        metersPerSecond: Double,
        mode: SpeedDisplayMode,
        units: UnitPreference
    ) -> (number: String, unit: String)? {
        guard metersPerSecond.isFinite, metersPerSecond > 0.1 else { return nil }
        switch mode {
        case .pace, .swimPace100, .rowingSplit:
            let (meters, suffix): (Double, String) = switch mode {
            case .swimPace100: units == .imperial ? (91.44, "/100yd") : (100, "/100m")
            case .rowingSplit: (500, "/500m")
            default: (units == .imperial ? RunLabFormatting.metersPerMile : 1000, units.paceUnitShort)
            }
            let seconds = meters / metersPerSecond
            guard seconds.isFinite, seconds > 0, seconds.rounded() < 3600 else { return nil }
            let rounded = Int(seconds.rounded())
            return (String(format: "%d:%02d", rounded / 60, rounded % 60), suffix)
        case .speed:
            let value = RunLabFormatting.speedValue(metersPerSecond: metersPerSecond, units: units)
            guard value.isFinite, value > 0 else { return nil }
            return (value.formatted(.number.precision(.fractionLength(1))), units.speedUnitShort)
        }
    }

    static func formatSpeedOrPace(metersPerSecond: Double, activity: WorkoutActivity, units: UnitPreference) -> String {
        let mode = speedDisplayMode(for: activity)
        guard let parts = formatPaceComponents(metersPerSecond: metersPerSecond, mode: mode, units: units) else {
            return "—"
        }
        return mode == .speed ? "\(parts.number) \(parts.unit)" : "\(parts.number)\(parts.unit)"
    }

    static func singleSourceSteps(
        for workout: HealthKitWorkoutRecord,
        activeWindows: [TimeIntervalWindow]? = nil
    ) -> [QuantityIntervalSample] {
        let valid = workout.stepCountSamples.filter { sample in
            guard sample.source != nil, sample.value.isFinite, sample.value > 0, sample.duration > 0 else {
                return false
            }
            if let activeWindows {
                let win = TimeIntervalWindow(start: sample.start, end: sample.end)
                return activeWindows.contains { $0.intersects(win) }
            }
            return true
        }
        let sources = Dictionary(grouping: valid) { $0.source! }
        func rank(_ source: SampleSourceMetadata) -> Int {
            (source.isWatch ? 4 : 0) + (source == workout.source ? 2 : source.bundleIdentifier == workout.source.bundleIdentifier ? 1 : 0)
        }
        guard let best = sources.keys.map(rank).max() else { return [] }
        let selected = sources.keys.filter { rank($0) == best }
        guard selected.count == 1, let source = selected.first else { return [] }
        return (sources[source] ?? []).sorted { $0.start < $1.start }
    }

    static func mergedWindows(_ windows: [TimeIntervalWindow]) -> [TimeIntervalWindow] {
        let sorted = windows.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var result: [TimeIntervalWindow] = []
        for window in sorted {
            if let last = result.last, window.start <= last.end {
                result[result.count - 1].end = max(last.end, window.end)
            } else {
                result.append(window)
            }
        }
        return result
    }

    static func subtractWindows(from baseWindows: [TimeIntervalWindow], removing exclusions: [TimeIntervalWindow]) -> [TimeIntervalWindow] {
        let sortedBase = mergedWindows(baseWindows)
        let sortedExclusions = mergedWindows(exclusions)
        guard !sortedExclusions.isEmpty else { return sortedBase }
        var output: [TimeIntervalWindow] = []
        for base in sortedBase {
            var remaining = [base]
            for excl in sortedExclusions {
                remaining = remaining.flatMap { window -> [TimeIntervalWindow] in
                    guard window.intersects(excl) else { return [window] }
                    var pieces: [TimeIntervalWindow] = []
                    if excl.start > window.start {
                        pieces.append(TimeIntervalWindow(start: window.start, end: excl.start))
                    }
                    if excl.end < window.end {
                        pieces.append(TimeIntervalWindow(start: excl.end, end: window.end))
                    }
                    return pieces
                }
            }
            output.append(contentsOf: remaining)
        }
        return output
    }

    static func mergedPauseIntervals(for session: MatchedRunSession) -> [TimeIntervalWindow] {
        var raw = session.healthKitWorkout?.pauseIntervals ?? []
        if let tm = session.treadmillSession {
            let shift = session.matchMetadata?.clockOffsetSeconds ?? 0
            raw.append(contentsOf: tm.interruptionIntervals.map {
                TimeIntervalWindow(start: $0.start.addingTimeInterval(shift), end: $0.end.addingTimeInterval(shift))
            })
        }
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let limit = session.healthKitWorkout?.endDate ?? session.endDate
        let clamped = raw.compactMap { window -> TimeIntervalWindow? in
            let s = max(origin, window.start)
            let e = min(limit, window.end)
            return e > s ? TimeIntervalWindow(start: s, end: e) : nil
        }
        return mergedWindows(clamped)
    }

    static func stepCountSummary(
        for session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> (totalSteps: Double, cadenceSPM: Double?)? {
        guard session.activity.isFootActivity else { return nil }
        if let bio = analysis?.biomechanics.value {
            let cadence = (bio.cadenceStepsPerMinute.isFinite && bio.cadenceStepsPerMinute >= 20 && bio.cadenceStepsPerMinute <= 260)
                ? bio.cadenceStepsPerMinute
                : nil
            return (bio.totalSteps, cadence)
        }
        guard let watch = session.healthKitWorkout else { return nil }
        let steps = singleSourceSteps(for: watch)
        guard !steps.isEmpty else { return nil }
        let total = steps.reduce(0) { $0 + $1.value }
        guard total.isFinite, total > 0 else { return nil }
        let duration = session.activeDurationSeconds
        guard duration > 0 else { return (total, nil) }
        let rawCadence = total / duration * 60.0
        let cadence = (rawCadence.isFinite && rawCadence >= 20 && rawCadence <= 260) ? rawCadence : nil
        return (total, cadence)
    }

    static func watchSpeedSamples(
        for session: MatchedRunSession,
        origin: Date,
        end: Double,
        bucketed: Bool = true
    ) -> (points: [(second: Double, speedMPS: Double)], gapThreshold: Double) {
        guard session.activity.usesDistance, let watch = session.healthKitWorkout else { return ([], 30) }
        let pauses = mergedPauseIntervals(for: session)
        let pauseRanges = pauses.map { $0.start.timeIntervalSince(origin)...$0.end.timeIntervalSince(origin) }
        let maxPlausibleSpeed: Double = {
            switch session.activity {
            case .running: 12.0
            case .walking: 4.5
            case .hiking: 5.0
            case .cycling: 30.0
            case .swimming: 4.0
            case .other: 30.0
            }
        }()

        func nonPausedMedianSpacing(_ seconds: [Double]) -> Double? {
            guard seconds.count >= 2 else { return nil }
            var spacings: [Double] = []
            spacings.reserveCapacity(seconds.count - 1)
            for i in 1..<seconds.count {
                let prev = seconds[i - 1]
                let curr = seconds[i]
                let crossesPause = pauseRanges.contains { $0.lowerBound < curr && $0.upperBound > prev }
                let dt = curr - prev
                if !crossesPause && dt > 0 && dt.isFinite {
                    spacings.append(dt)
                }
            }
            guard !spacings.isEmpty else { return nil }
            spacings.sort()
            return spacings[spacings.count / 2]
        }

        func adaptiveThreshold(for seconds: [Double], fallbackDuration: Double) -> Double {
            let median = nonPausedMedianSpacing(seconds) ?? fallbackDuration
            return max(30.0, median * 2.5)
        }

        func coverageSpan(_ seconds: [Double]) -> Double {
            guard let first = seconds.first, let last = seconds.last, last > first else { return 0 }
            return last - first
        }

        func buildDistanceSpeedSamples() -> (points: [(second: Double, speedMPS: Double)], gapThreshold: Double) {
            guard !watch.watchDistanceSamples.isEmpty else { return ([], 30) }
            var rawValid: [(start: Double, end: Double, meters: Double, activeDuration: Double)] = []
            var durations: [Double] = []
            for sample in watch.watchDistanceSamples {
                let dt = sample.duration
                guard dt > 0, sample.value.isFinite, sample.value >= 0 else { continue }
                let win = TimeIntervalWindow(start: sample.start, end: sample.end)
                let activeSlices = subtractWindows(from: [win], removing: pauses)
                let activeDt = activeSlices.reduce(0.0) { $0 + $1.duration }
                let pausedFraction = 1.0 - (activeDt / dt)
                guard pausedFraction < 0.8, activeDt > 0 else { continue }
                let mps = min(maxPlausibleSpeed, sample.value / activeDt)
                guard mps.isFinite, mps > 0.1 else { continue }
                guard let largestSlice = activeSlices.max(by: { $0.duration < $1.duration }) else { continue }
                let s = max(0, largestSlice.start.timeIntervalSince(origin))
                let e = min(end, largestSlice.end.timeIntervalSince(origin))
                guard e > s else { continue }
                rawValid.append((s, e, sample.value, activeDt))
                durations.append(activeDt)
            }
            guard !rawValid.isEmpty else { return ([], 30) }
            let sortedDurations = durations.sorted()
            let medianDuration = sortedDurations[sortedDurations.count / 2]

            if medianDuration < 6.0 && rawValid.count >= 4 {
                let sorted = rawValid.sorted { $0.start < $1.start }
                let windowSeconds = 14.0
                let minSpan = 6.0
                var chunks: [[(start: Double, end: Double, meters: Double, activeDuration: Double)]] = []
                var currentChunk: [(start: Double, end: Double, meters: Double, activeDuration: Double)] = []
                for item in sorted {
                    if let prev = currentChunk.last {
                        let crossesPause = pauseRanges.contains { $0.lowerBound < item.start && $0.upperBound > prev.end }
                        if crossesPause || (item.start - prev.end) >= 10.0 {
                            chunks.append(currentChunk)
                            currentChunk = []
                        }
                    }
                    currentChunk.append(item)
                }
                if !currentChunk.isEmpty { chunks.append(currentChunk) }

                var rolled: [(second: Double, speedMPS: Double)] = []
                for chunk in chunks {
                    var left = 0
                    var sumMeters = 0.0
                    var emitted = false
                    for right in chunk.indices {
                        sumMeters += chunk[right].meters
                        while left < right && (chunk[right].end - chunk[left].start) > windowSeconds {
                            sumMeters -= chunk[left].meters
                            left += 1
                        }
                        let span = chunk[right].end - chunk[left].start
                        if span >= minSpan {
                            let mps = min(maxPlausibleSpeed, sumMeters / span)
                            if mps.isFinite, mps > 0.1 {
                                rolled.append(((chunk[left].start + chunk[right].end) / 2.0, mps))
                                emitted = true
                            }
                        }
                    }
                    if !emitted, let first = chunk.first, let last = chunk.last {
                        let span = last.end - first.start
                        let totalMeters = chunk.reduce(0.0) { $0 + $1.meters }
                        if span >= 3.0 {
                            let mps = min(maxPlausibleSpeed, totalMeters / span)
                            if mps.isFinite, mps > 0.1 {
                                rolled.append(((first.start + last.end) / 2.0, mps))
                            }
                        }
                    }
                }
                if !rolled.isEmpty {
                    let threshold = adaptiveThreshold(for: rolled.map(\.second), fallbackDuration: windowSeconds)
                    return (rolled, threshold)
                }
            }

            let points = rawValid.map { item -> (second: Double, speedMPS: Double) in
                ((item.start + item.end) / 2.0, min(maxPlausibleSpeed, item.meters / item.activeDuration))
            }.sorted { $0.second < $1.second }
            let threshold = adaptiveThreshold(for: points.map(\.second), fallbackDuration: medianDuration)
            return (points, threshold)
        }

        if session.isRun && !watch.watchRunningSpeedSamples.isEmpty {
            var rawDurations: [Double] = []
            let raw = watch.watchRunningSpeedSamples.compactMap { sample -> (second: Double, speedMPS: Double)? in
                guard sample.value.isFinite, sample.value > 0.1, sample.value <= maxPlausibleSpeed else { return nil }
                let dt = sample.duration
                let sec: Double
                if dt > 0 {
                    let win = TimeIntervalWindow(start: sample.start, end: sample.end)
                    let activeSlices = subtractWindows(from: [win], removing: pauses)
                    let activeDt = activeSlices.reduce(0.0) { $0 + $1.duration }
                    guard (1.0 - activeDt / dt) < 0.8,
                          let largestSlice = activeSlices.max(by: { $0.duration < $1.duration }) else { return nil }
                    sec = largestSlice.start.addingTimeInterval(largestSlice.duration / 2).timeIntervalSince(origin)
                    rawDurations.append(activeDt)
                } else {
                    let insidePause = pauses.contains { $0.start <= sample.start && sample.start < $0.end }
                    guard !insidePause else { return nil }
                    sec = sample.start.timeIntervalSince(origin)
                }
                guard sec >= 0, sec <= end else { return nil }
                return (sec, sample.value)
            }.sorted { $0.second < $1.second }

            if !raw.isEmpty {
                let rawSeconds = raw.map(\.second)
                if raw.count < 25 {
                    let distanceResult = buildDistanceSpeedSamples()
                    let distanceSeconds = distanceResult.points.map(\.second)
                    if !distanceResult.points.isEmpty
                        && (distanceResult.points.count > raw.count
                            || coverageSpan(distanceSeconds) > coverageSpan(rawSeconds) * 1.25) {
                        return distanceResult
                    }
                }
                if bucketed {
                    let bucketSize = max(10.0, min(20.0, (end / 100.0).rounded()))
                    if raw.count > 40 && (nonPausedMedianSpacing(rawSeconds) ?? 999) < bucketSize * 0.7 {
                        var bucketedPoints: [(second: Double, speedMPS: Double)] = []
                        var bucketStart = raw[0].second
                        var bucketEnd = raw[0].second
                        var bucketSpeedSum = 0.0
                        var bucketCount = 0

                        func flush() {
                            guard bucketCount > 0 else { return }
                            let avgSpeed = bucketSpeedSum / Double(bucketCount)
                            if avgSpeed.isFinite, avgSpeed > 0.1, avgSpeed <= maxPlausibleSpeed {
                                bucketedPoints.append(((bucketStart + bucketEnd) / 2.0, avgSpeed))
                            }
                        }

                        for item in raw {
                            let crossesPause = pauseRanges.contains { $0.lowerBound < item.second && $0.upperBound > bucketEnd }
                            let gap = item.second - bucketEnd
                            if (item.second - bucketStart > bucketSize) || crossesPause || gap >= 15.0 {
                                flush()
                                bucketStart = item.second
                                bucketEnd = item.second
                                bucketSpeedSum = 0
                                bucketCount = 0
                            }
                            bucketEnd = max(bucketEnd, item.second)
                            bucketSpeedSum += item.speedMPS
                            bucketCount += 1
                        }
                        flush()
                        if !bucketedPoints.isEmpty {
                            return (bucketedPoints, adaptiveThreshold(for: bucketedPoints.map(\.second), fallbackDuration: bucketSize))
                        }
                    }
                }
                let sortedDurations = rawDurations.sorted()
                let medianDuration = sortedDurations.isEmpty ? 15.0 : sortedDurations[sortedDurations.count / 2]
                return (raw, adaptiveThreshold(for: rawSeconds, fallbackDuration: medianDuration))
            }
        }

        return buildDistanceSpeedSamples()
    }

    static func watchCadenceSamples(
        for session: MatchedRunSession,
        origin: Date,
        end: Double
    ) -> (points: [(second: Double, spm: Double)], gapThreshold: Double) {
        guard session.activity.isFootActivity, let watch = session.healthKitWorkout else { return ([], 30) }
        let pauses = mergedPauseIntervals(for: session)
        let pauseRanges = pauses.map { $0.start.timeIntervalSince(origin)...$0.end.timeIntervalSince(origin) }
        let steps = singleSourceSteps(for: watch)
        var rawValid: [(start: Double, end: Double, steps: Double, activeDuration: Double)] = []
        var durations: [Double] = []
        for sample in steps {
            let dt = sample.duration
            guard dt > 0, sample.value.isFinite, sample.value > 0 else { continue }
            let win = TimeIntervalWindow(start: sample.start, end: sample.end)
            let activeSlices = subtractWindows(from: [win], removing: pauses)
            let activeDt = activeSlices.reduce(0.0) { $0 + $1.duration }
            guard (1.0 - activeDt / dt) < 0.8, activeDt > 0,
                  let largestSlice = activeSlices.max(by: { $0.duration < $1.duration }) else { continue }
            let s = max(0, largestSlice.start.timeIntervalSince(origin))
            let e = min(end, largestSlice.end.timeIntervalSince(origin))
            guard e > s else { continue }
            rawValid.append((s, e, sample.value, activeDt))
            durations.append(activeDt)
        }
        guard !rawValid.isEmpty else { return ([], 30) }

        func adaptiveThreshold(for seconds: [Double], fallbackDuration: Double) -> Double {
            var spacings: [Double] = []
            if seconds.count >= 2 {
                spacings.reserveCapacity(seconds.count - 1)
                for i in 1..<seconds.count {
                    let prev = seconds[i - 1]
                    let curr = seconds[i]
                    let crossesPause = pauseRanges.contains { $0.lowerBound < curr && $0.upperBound > prev }
                    let dt = curr - prev
                    if !crossesPause && dt > 0 && dt.isFinite {
                        spacings.append(dt)
                    }
                }
                spacings.sort()
            }
            let medianSpacing = spacings.isEmpty ? fallbackDuration : spacings[spacings.count / 2]
            return max(30.0, medianSpacing * 2.5)
        }

        let sortedDurations = durations.sorted()
        let medianDuration = sortedDurations[sortedDurations.count / 2]

        if medianDuration < 10.0 && rawValid.count >= 4 {
            let sorted = rawValid.sorted { $0.start < $1.start }
            let windowSeconds = 26.0
            let minSpan = 14.0
            var chunks: [[(start: Double, end: Double, steps: Double, activeDuration: Double)]] = []
            var currentChunk: [(start: Double, end: Double, steps: Double, activeDuration: Double)] = []
            for item in sorted {
                if let prev = currentChunk.last {
                    let crossesPause = pauseRanges.contains { $0.lowerBound < item.start && $0.upperBound > prev.end }
                    if crossesPause || (item.start - prev.end) >= 10.0 {
                        chunks.append(currentChunk)
                        currentChunk = []
                    }
                }
                currentChunk.append(item)
            }
            if !currentChunk.isEmpty { chunks.append(currentChunk) }

            var rolled: [(second: Double, spm: Double)] = []
            for chunk in chunks {
                var left = 0
                var sumSteps = 0.0
                var emitted = false
                for right in chunk.indices {
                    sumSteps += chunk[right].steps
                    while left < right && (chunk[right].end - chunk[left].start) > windowSeconds {
                        sumSteps -= chunk[left].steps
                        left += 1
                    }
                    let span = chunk[right].end - chunk[left].start
                    if span >= minSpan {
                        let spm = sumSteps / span * 60.0
                        if spm.isFinite, spm >= 20, spm <= 260 {
                            rolled.append(((chunk[left].start + chunk[right].end) / 2.0, spm))
                            emitted = true
                        }
                    }
                }
                if !emitted, let first = chunk.first, let last = chunk.last {
                    let span = last.end - first.start
                    let totalSteps = chunk.reduce(0.0) { $0 + $1.steps }
                    if span >= 8.0 {
                        let spm = totalSteps / span * 60.0
                        if spm.isFinite, spm >= 20, spm <= 260 {
                            rolled.append(((first.start + last.end) / 2.0, spm))
                        }
                    }
                }
            }
            if !rolled.isEmpty {
                return (rolled, adaptiveThreshold(for: rolled.map(\.second), fallbackDuration: windowSeconds))
            }
        }

        let points = rawValid.compactMap { item -> (second: Double, spm: Double)? in
            guard item.activeDuration >= 3.0 else { return nil }
            let spm = item.steps / item.activeDuration * 60.0
            guard spm.isFinite, spm >= 20, spm <= 260 else { return nil }
            return ((item.start + item.end) / 2.0, spm)
        }.sorted { $0.second < $1.second }
        return (points, adaptiveThreshold(for: points.map(\.second), fallbackDuration: medianDuration))
    }

    static func cumulativeDistanceSeries(
        for session: MatchedRunSession,
        trace: [SynchronizedTracePoint],
        origin: Date,
        end: Double
    ) -> [(second: Double, meters: Double)] {
        guard session.activity.usesDistance else { return [] }
        if let tm = session.treadmillSession {
            let shift = session.matchMetadata?.clockOffsetSeconds ?? 0
            let points = tm.samples.compactMap { sample -> (second: Double, meters: Double)? in
                guard let dist = sample.cumulativeDistanceMeters, dist.isFinite, dist >= 0 else { return nil }
                let sec = sample.timestamp.addingTimeInterval(shift).timeIntervalSince(origin)
                guard sec >= 0, sec <= end else { return nil }
                return (sec, dist)
            }.sorted { $0.second < $1.second }
            if points.count >= 2 { return points }
        }
        if let watch = session.healthKitWorkout, !watch.watchDistanceSamples.isEmpty {
            let sorted = watch.watchDistanceSamples
                .filter { $0.value.isFinite && $0.value > 0 && $0.duration > 0 }
                .sorted { $0.end < $1.end }
            var total = 0.0
            var points: [(second: Double, meters: Double)] = [(0, 0)]
            for sample in sorted {
                let sec = sample.end.timeIntervalSince(origin)
                guard sec >= 0, sec <= end else { continue }
                total += sample.value
                points.append((sec, total))
            }
            if points.count >= 3 { return points }
        }
        var total = 0.0
        var prevSec: Double?
        var points: [(second: Double, meters: Double)] = []
        for point in trace {
            if let prev = prevSec, !point.isGap, let speed = point.speedMetersPerSecond, speed.isFinite, speed > 0 {
                let dt = max(0, min(5.0, point.elapsedSeconds - prev))
                total += speed * dt
                points.append((point.elapsedSeconds, total))
            }
            prevSec = point.elapsedSeconds
        }
        return total > 0 && points.count >= 2 ? points : []
    }

    static func hasPlottableChartData(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot) -> Bool {
        if analysis.synchronizedTrace.contains(where: {
            !$0.isGap && ($0.heartRateBPM != nil || $0.speedMetersPerSecond != nil || $0.inclinePercent != nil)
        }) {
            return true
        }
        guard let watch = session.healthKitWorkout else { return false }
        if watch.heartRateSamples.contains(where: { $0.bpm.isFinite && $0.bpm > 0 }) {
            return true
        }
        let origin = watch.startDate
        let end = max(1, watch.endDate.timeIntervalSince(origin))
        if !watchSpeedSamples(for: session, origin: origin, end: end).points.isEmpty {
            return true
        }
        if session.activity.isFootActivity && !watchCadenceSamples(for: session, origin: origin, end: end).points.isEmpty {
            return true
        }
        return false
    }

    static func interpolateDistance(
        at second: Double,
        in series: [(second: Double, meters: Double)]
    ) -> Double? {
        guard series.count >= 2 else { return nil }
        var low = 0
        var high = series.count - 1
        while low < high {
            let mid = (low + high) / 2
            if series[mid].second < second {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return series[0].meters }
        let prev = series[low - 1]
        let curr = series[low]
        let dt = curr.second - prev.second
        if dt <= 0 { return curr.meters }
        let fraction = min(1, max(0, (second - prev.second) / dt))
        return prev.meters + (curr.meters - prev.meters) * fraction
    }
}

private struct TelemetryTrack {
    struct Sample: Identifiable {
        let id: Int
        let second: Double
        let low: Double
        let high: Double
        let value: Double
        let segment: Int
        let segmentCount: Int
        var isRangeCapsule: Bool { high - low > 1e-6 }
    }

    let samples: [Sample]
    let range: ClosedRange<Double>?
    let binWidth: Double
    let effectiveBins: Int

    static let maxTargetBins = 80

    init(
        _ trace: [SynchronizedTracePoint],
        totalDuration: Double? = nil,
        pauseBands: [ClosedRange<Double>] = [],
        smooth: Bool = false,
        minimumGapSeconds: Double = 10,
        value: (SynchronizedTracePoint) -> Double?
    ) {
        var rawSegments: [[(second: Double, value: Double)]] = []
        var current: [(second: Double, value: Double)] = []
        var previousSecond: Double?
        var crossedPause = false

        for point in trace {
            if point.qualityFlag == .paused || point.isGap { crossedPause = true }
            guard !point.isGap, let y = value(point), y.isFinite else {
                continue
            }
            if let prev = previousSecond {
                let dt = point.elapsedSeconds - prev
                if crossedPause || dt >= minimumGapSeconds {
                    if !current.isEmpty {
                        rawSegments.append(current)
                        current = []
                    }
                }
            }
            current.append((point.elapsedSeconds, y))
            crossedPause = false
            previousSecond = point.elapsedSeconds
        }
        if !current.isEmpty {
            rawSegments.append(current)
        }

        let resolvedEnd = max(1.0, totalDuration ?? trace.last?.elapsedSeconds ?? previousSecond ?? 1.0)
        let built = Self.buildBinnedTrack(
            rawSegments: rawSegments,
            totalDuration: resolvedEnd,
            pauseBands: pauseBands,
            smooth: smooth
        )
        samples = built.samples
        range = built.range
        binWidth = built.binWidth
        effectiveBins = built.effectiveBins
    }

    init(
        timedValues: [(second: Double, value: Double)],
        totalDuration: Double? = nil,
        pauseBands: [ClosedRange<Double>] = [],
        smooth: Bool = false,
        minimumGapSeconds: Double = 20
    ) {
        let valid = timedValues.filter { $0.second.isFinite && $0.value.isFinite }.sorted { $0.second < $1.second }
        guard !valid.isEmpty else {
            samples = []
            range = nil
            binWidth = 1.0
            effectiveBins = Self.maxTargetBins
            return
        }

        var rawSegments: [[(second: Double, value: Double)]] = []
        var current: [(second: Double, value: Double)] = []
        var previousSecond: Double?

        for item in valid {
            if let prev = previousSecond {
                let dt = item.second - prev
                let crossedPause = pauseBands.contains { $0.lowerBound < item.second && $0.upperBound > prev }
                if crossedPause || dt >= minimumGapSeconds {
                    if !current.isEmpty {
                        rawSegments.append(current)
                        current = []
                    }
                }
            }
            current.append((item.second, item.value))
            previousSecond = item.second
        }
        if !current.isEmpty {
            rawSegments.append(current)
        }

        let resolvedEnd = max(1.0, totalDuration ?? valid.last?.second ?? 1.0)
        let built = Self.buildBinnedTrack(
            rawSegments: rawSegments,
            totalDuration: resolvedEnd,
            pauseBands: pauseBands,
            smooth: smooth
        )
        samples = built.samples
        range = built.range
        binWidth = built.binWidth
        effectiveBins = built.effectiveBins
    }

    private static func buildBinnedTrack(
        rawSegments: [[(second: Double, value: Double)]],
        totalDuration: Double,
        pauseBands: [ClosedRange<Double>],
        smooth: Bool
    ) -> (samples: [Sample], range: ClosedRange<Double>?, binWidth: Double, effectiveBins: Int) {
        guard !rawSegments.isEmpty else {
            let fallbackBinWidth = max(1.0, totalDuration / Double(maxTargetBins))
            return ([], nil, fallbackBinWidth, maxTargetBins)
        }

        var spacings: [Double] = []
        for segment in rawSegments where segment.count >= 2 {
            for i in 1..<segment.count {
                let prev = segment[i - 1].second
                let curr = segment[i].second
                let dt = curr - prev
                let crossesPause = pauseBands.contains { $0.lowerBound < curr && $0.upperBound > prev }
                if !crossesPause && dt > 0 && dt.isFinite {
                    spacings.append(dt)
                }
            }
        }
        spacings.sort()
        let medianSpacing = spacings.isEmpty ? 1.0 : spacings[spacings.count / 2]
        let minBinWidth = max(1.0, medianSpacing * 1.15)
        let effectiveBins = min(maxTargetBins, max(12, Int((totalDuration / minBinWidth).rounded(.down))))
        let binWidth = max(1.0, totalDuration / Double(effectiveBins))

        struct RawBin {
            let bin: Int
            let second: Double
            var low: Double
            var high: Double
            let value: Double
        }

        var allSamples: [Sample] = []
        var trackLow = Double.infinity
        var trackHigh = -Double.infinity
        var nextID = 0

        for (segOffset, segment) in rawSegments.enumerated() {
            guard !segment.isEmpty else { continue }
            let segmentNumber = segOffset + 1

            var binned: [RawBin] = []
            var currentBin: Int?
            var bucket: [(second: Double, value: Double)] = []

            func flushBucket(_ bin: Int) {
                guard !bucket.isEmpty else { return }
                let meanSec = bucket.reduce(0.0) { $0 + $1.second } / Double(bucket.count)
                let gridCenter = min(totalDuration, max(0, (Double(bin) + 0.5) * binWidth))
                let insidePause = pauseBands.contains { $0.contains(gridCenter) }
                let sec = insidePause ? meanSec : gridCenter

                let sortedVals = bucket.map(\.value).sorted()
                let trim = (smooth && sortedVals.count >= 6) ? 1 : 0
                let lowVal = sortedVals[trim]
                let highVal = sortedVals[sortedVals.count - 1 - trim]
                let centerVal: Double = smooth
                    ? (bucket.reduce(0.0) { $0 + $1.value } / Double(bucket.count))
                    : sortedVals[sortedVals.count / 2]
                binned.append(RawBin(bin: bin, second: sec, low: lowVal, high: highVal, value: centerVal))
            }

            for point in segment {
                let bin = min(effectiveBins - 1, max(0, Int((max(0, point.second) / binWidth).rounded(.down))))
                if let active = currentBin, bin != active {
                    flushBucket(active)
                    bucket.removeAll(keepingCapacity: true)
                }
                currentBin = bin
                bucket.append(point)
            }
            if let active = currentBin {
                flushBucket(active)
            }

            // Connect consecutive adjacent active columns via midpoints so climbs/drops form smooth vertical ovals
            if smooth && binned.count >= 2 {
                for i in 1..<binned.count {
                    guard binned[i].bin == binned[i - 1].bin + 1 else { continue }
                    if binned[i - 1].high < binned[i].low {
                        let mid = (binned[i - 1].high + binned[i].low) / 2.0
                        binned[i - 1].high = mid
                        binned[i].low = mid
                    } else if binned[i - 1].low > binned[i].high {
                        let mid = (binned[i - 1].low + binned[i].high) / 2.0
                        binned[i - 1].low = mid
                        binned[i].high = mid
                    }
                }
            }

            let segCount = binned.count
            for item in binned {
                if item.low < trackLow { trackLow = item.low }
                if item.high > trackHigh { trackHigh = item.high }
                allSamples.append(
                    Sample(
                        id: nextID,
                        second: item.second,
                        low: item.low,
                        high: item.high,
                        value: item.value,
                        segment: segmentNumber,
                        segmentCount: segCount
                    )
                )
                nextID += 1
            }
        }

        let resolvedRange = trackLow <= trackHigh ? trackLow...trackHigh : nil
        return (allSamples, resolvedRange, binWidth, effectiveBins)
    }

    func nearestValue(to targetSecond: Double, maxDistance: Double = 3.0) -> Double? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].second < targetSecond {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let candidate: Sample
        if low == 0 {
            candidate = samples[0]
        } else {
            let prev = samples[low - 1]
            let curr = samples[low]
            candidate = abs(prev.second - targetSecond) <= abs(curr.second - targetSecond) ? prev : curr
        }
        return abs(candidate.second - targetSecond) <= maxDistance ? candidate.value : nil
    }
}

struct SynchronizedChartsView: View {
    let trace: [SynchronizedTracePoint]
    let intervals: [DetectedInterval]
    let units: UnitPreference
    let session: MatchedRunSession?

    private let heart: TelemetryTrack
    private let heartGapThreshold: Double
    private let speed: TelemetryTrack
    private let speedMPSFallback: TelemetryTrack
    private let speedFromWatchFallback: Bool
    private let speedGapThreshold: Double
    private let cadence: TelemetryTrack
    private let cadenceGapThreshold: Double
    private let grade: TelemetryTrack
    private let heartDomain: ClosedRange<Double>
    private let speedDomain: ClosedRange<Double>
    private let cadenceDomain: ClosedRange<Double>
    private let gradeDomain: ClosedRange<Double>
    private let pauseBands: [ClosedRange<Double>]
    private let pauseBaselineSeconds: [Double]
    private let totalPausedSeconds: Double
    private let cumulativeDistance: [(second: Double, meters: Double)]
    private let end: Double
    private let activity: WorkoutActivity
    private let speedDisplayMode: WorkoutTelemetryFormatting.SpeedDisplayMode
    private let showIntervalBands: Bool

    private let averageHR: Double?
    private let averageSpeedMPS: Double?
    private let averageCadenceSPM: Double?
    private let averageIncline: Double?

    @State private var scrubbedSecond: Double?
    @State private var isPinnedByTap = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(
        trace: [SynchronizedTracePoint],
        intervals: [DetectedInterval],
        units: UnitPreference,
        session: MatchedRunSession? = nil
    ) {
        self.trace = trace
        self.intervals = intervals
        self.units = units
        self.session = session

        let resolvedActivity = session?.activity ?? .running
        self.activity = resolvedActivity
        self.speedDisplayMode = WorkoutTelemetryFormatting.speedDisplayMode(for: resolvedActivity)
        self.showIntervalBands = session?.isIndoorRun ?? !intervals.isEmpty

        let origin = session?.healthKitWorkout?.startDate ?? session?.startDate ?? trace.first?.timestamp ?? Date()
        let maximum = max(
            1,
            session.map { ($0.healthKitWorkout?.endDate ?? $0.endDate).timeIntervalSince(origin) } ?? trace.last?.elapsedSeconds ?? 1
        )
        end = maximum

        let resolvedPauseWindows: [TimeIntervalWindow] = session.map(WorkoutTelemetryFormatting.mergedPauseIntervals(for:)) ?? []
        let computedPauseBands = resolvedPauseWindows.compactMap { win -> ClosedRange<Double>? in
            let s = max(0, win.start.timeIntervalSince(origin))
            let e = min(maximum, win.end.timeIntervalSince(origin))
            return e - s >= 3 ? s...e : nil
        }
        pauseBands = computedPauseBands
        totalPausedSeconds = resolvedPauseWindows.reduce(0.0) { $0 + $1.duration }

        let traceHeartTrack = TelemetryTrack(trace, totalDuration: maximum, pauseBands: computedPauseBands, smooth: true) { $0.heartRateBPM }
        func buildWatchHeartTrack(_ watch: HealthKitWorkoutRecord) -> (track: TelemetryTrack, gapThreshold: Double)? {
            let hrValues = watch.heartRateSamples.compactMap { sample -> (second: Double, value: Double)? in
                guard sample.bpm.isFinite, sample.bpm > 0 else { return nil }
                let insidePause = resolvedPauseWindows.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
                guard !insidePause else { return nil }
                let sec = sample.timestamp.timeIntervalSince(origin)
                guard sec >= 0, sec <= maximum else { return nil }
                return (sec, sample.bpm)
            }.sorted { $0.second < $1.second }
            guard !hrValues.isEmpty else { return nil }

            var hrSpacings: [Double] = []
            if hrValues.count >= 2 {
                hrSpacings.reserveCapacity(hrValues.count - 1)
                for i in 1..<hrValues.count {
                    let prev = hrValues[i - 1].second
                    let curr = hrValues[i].second
                    let crossesPause = computedPauseBands.contains { $0.lowerBound < curr && $0.upperBound > prev }
                    let dt = curr - prev
                    if !crossesPause && dt > 0 && dt.isFinite {
                        hrSpacings.append(dt)
                    }
                }
                hrSpacings.sort()
            }
            let medianHRSpacing = hrSpacings.isEmpty ? 15.0 : hrSpacings[hrSpacings.count / 2]
            let gap = min(90.0, max(40.0, medianHRSpacing * 3.0))
            let track = TelemetryTrack(timedValues: hrValues, totalDuration: maximum, pauseBands: computedPauseBands, smooth: true, minimumGapSeconds: gap)
            return (track, gap)
        }

        let heartTrack: TelemetryTrack
        if session?.treadmillSession == nil,
           let watch = session?.healthKitWorkout,
           !watch.heartRateSamples.isEmpty,
           let watchHeart = buildWatchHeartTrack(watch) {
            heartTrack = watchHeart.track
            heartGapThreshold = watchHeart.gapThreshold
        } else if traceHeartTrack.range != nil {
            heartTrack = traceHeartTrack
            heartGapThreshold = 15.0
        } else if let watch = session?.healthKitWorkout,
                  !watch.heartRateSamples.isEmpty,
                  let watchHeart = buildWatchHeartTrack(watch) {
            heartTrack = watchHeart.track
            heartGapThreshold = watchHeart.gapThreshold
        } else {
            heartTrack = traceHeartTrack
            heartGapThreshold = 15.0
        }

        let traceSpeedTrack = TelemetryTrack(trace, totalDuration: maximum, pauseBands: computedPauseBands, smooth: true) { point in
            point.speedMetersPerSecond.map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
        }
        if traceSpeedTrack.range != nil {
            speed = traceSpeedTrack
            speedMPSFallback = TelemetryTrack(trace, totalDuration: maximum, pauseBands: computedPauseBands, smooth: true) { $0.speedMetersPerSecond }
            speedFromWatchFallback = false
            speedGapThreshold = 10
        } else if let session {
            let watchSpeed = WorkoutTelemetryFormatting.watchSpeedSamples(for: session, origin: origin, end: maximum, bucketed: false)
            if watchSpeed.points.count >= 2 {
                speed = TelemetryTrack(
                    timedValues: watchSpeed.points.map { ($0.second, RunLabFormatting.speedValue(metersPerSecond: $0.speedMPS, units: units)) },
                    totalDuration: maximum,
                    pauseBands: computedPauseBands,
                    smooth: true,
                    minimumGapSeconds: watchSpeed.gapThreshold
                )
                speedMPSFallback = TelemetryTrack(
                    timedValues: watchSpeed.points.map { ($0.second, $0.speedMPS) },
                    totalDuration: maximum,
                    pauseBands: computedPauseBands,
                    smooth: true,
                    minimumGapSeconds: watchSpeed.gapThreshold
                )
            } else {
                speed = TelemetryTrack(timedValues: [], totalDuration: maximum)
                speedMPSFallback = TelemetryTrack(timedValues: [], totalDuration: maximum)
            }
            speedFromWatchFallback = true
            speedGapThreshold = watchSpeed.gapThreshold
        } else {
            speed = traceSpeedTrack
            speedMPSFallback = TelemetryTrack(timedValues: [], totalDuration: maximum)
            speedFromWatchFallback = false
            speedGapThreshold = 10
        }

        let gradeTrack = TelemetryTrack(trace, totalDuration: maximum, pauseBands: computedPauseBands, smooth: false) { $0.inclinePercent }
        heart = heartTrack
        grade = gradeTrack

        let activeBins = [heartTrack, speed].compactMap { $0.range != nil ? $0.effectiveBins : nil }.max() ?? 56
        let pauseGridBins = min(TelemetryTrack.maxTargetBins, max(12, activeBins))
        let gridStep = max(1.0, maximum / Double(pauseGridBins))
        var baselineDots: [Double] = []
        for band in computedPauseBands {
            var addedForBand = false
            let startBin = max(0, Int((band.lowerBound / gridStep).rounded(.down)))
            let endBin = min(pauseGridBins - 1, Int((band.upperBound / gridStep).rounded(.down)))
            if startBin <= endBin {
                for bin in startBin...endBin {
                    let center = (Double(bin) + 0.5) * gridStep
                    if band.contains(center) {
                        baselineDots.append(center)
                        addedForBand = true
                    }
                }
            }
            if !addedForBand {
                baselineDots.append((band.lowerBound + band.upperBound) / 2.0)
            }
        }
        pauseBaselineSeconds = baselineDots

        let shouldShowCadence: Bool = {
            guard let session else { return false }
            guard session.activity.isFootActivity else { return false }
            return !session.isIndoorRun || gradeTrack.range == nil
        }()
        if shouldShowCadence, let session {
            let watchCadence = WorkoutTelemetryFormatting.watchCadenceSamples(for: session, origin: origin, end: maximum)
            if watchCadence.points.count >= 2 {
                cadence = TelemetryTrack(
                    timedValues: watchCadence.points.map { ($0.second, $0.spm) },
                    totalDuration: maximum,
                    pauseBands: computedPauseBands,
                    smooth: true,
                    minimumGapSeconds: watchCadence.gapThreshold
                )
            } else {
                cadence = TelemetryTrack(timedValues: [], totalDuration: maximum)
            }
            cadenceGapThreshold = watchCadence.gapThreshold
        } else {
            cadence = TelemetryTrack(timedValues: [], totalDuration: maximum)
            cadenceGapThreshold = 30
        }

        heartDomain = Self.paddedDomain(
            values: heartTrack.samples.flatMap { [$0.low, $0.high] },
            minimumSpan: 20,
            floorAtZero: false
        )
        speedDomain = Self.paddedDomain(
            values: speed.samples.flatMap { [$0.low, $0.high] },
            minimumSpan: units == .imperial ? 1.0 : 1.5,
            floorAtZero: false,
            topHeadroomRatio: 0.10,
            minimumTopHeadroom: 0.3
        )
        cadenceDomain = Self.paddedDomain(
            values: cadence.samples.flatMap { [$0.low, $0.high] },
            minimumSpan: 20,
            floorAtZero: false
        )
        gradeDomain = Self.paddedDomain(
            values: gradeTrack.samples.flatMap { [$0.low, $0.high] },
            minimumSpan: 2.0,
            floorAtZero: true
        )

        cumulativeDistance = session.map {
            WorkoutTelemetryFormatting.cumulativeDistanceSeries(for: $0, trace: trace, origin: origin, end: maximum)
        } ?? []

        var hrSum = 0.0, hrCount = 0
        var spdSum = 0.0, spdCount = 0
        var incSum = 0.0, incCount = 0

        for point in trace where !point.isGap {
            if let hr = point.heartRateBPM, hr.isFinite {
                hrSum += hr; hrCount += 1
            }
            if let spd = point.speedMetersPerSecond, spd.isFinite, spd > 0.1 {
                spdSum += spd; spdCount += 1
            }
            if let inc = point.inclinePercent, inc.isFinite {
                incSum += inc; incCount += 1
            }
        }

        let summaryAvgHR: Double? = {
            guard let session, !session.isRun,
                  let bpm = session.healthKitWorkout?.workoutAverageHeartRateBPM,
                  bpm.isFinite, bpm > 0 else { return nil }
            return bpm
        }()
        let rawSampleMeanHR: Double? = {
            guard let samples = session?.healthKitWorkout?.heartRateSamples, !samples.isEmpty else { return nil }
            var sum = 0.0
            var count = 0
            for sample in samples where sample.bpm.isFinite && sample.bpm > 0 {
                let insidePause = resolvedPauseWindows.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
                guard !insidePause else { continue }
                sum += sample.bpm
                count += 1
            }
            return count > 0 ? sum / Double(count) : nil
        }()
        if let summaryAvgHR {
            averageHR = summaryAvgHR
        } else if let rawSampleMeanHR {
            averageHR = rawSampleMeanHR
        } else if hrCount > 0 {
            averageHR = hrSum / Double(hrCount)
        } else if !heartTrack.samples.isEmpty {
            averageHR = heartTrack.samples.reduce(0) { $0 + $1.value } / Double(heartTrack.samples.count)
        } else {
            averageHR = nil
        }

        if let session,
           let dist = session.displayDistance?.value,
           dist.isFinite, dist > 0,
           session.activeDurationSeconds.isFinite,
           session.activeDurationSeconds > 0 {
            averageSpeedMPS = dist / session.activeDurationSeconds
        } else if spdCount > 0 {
            averageSpeedMPS = spdSum / Double(spdCount)
        } else if speedFromWatchFallback && !speedMPSFallback.samples.isEmpty {
            averageSpeedMPS = speedMPSFallback.samples.reduce(0) { $0 + $1.value } / Double(speedMPSFallback.samples.count)
        } else {
            averageSpeedMPS = nil
        }

        if let session, let summaryCadence = WorkoutTelemetryFormatting.stepCountSummary(for: session, analysis: nil)?.cadenceSPM {
            averageCadenceSPM = summaryCadence
        } else {
            averageCadenceSPM = cadence.samples.isEmpty
                ? nil
                : cadence.samples.reduce(0) { $0 + $1.value } / Double(cadence.samples.count)
        }
        averageIncline = incCount > 0 ? incSum / Double(incCount) : nil
    }

    private var selected: SynchronizedTracePoint? {
        guard !trace.isEmpty else { return nil }
        return nearestTracePoint(to: scrubbedSecond ?? 0)
    }

    private var xAxisTicks: [Double] {
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 180, 300, 600, 900, 1200, 1800, 3600]
        let step = steps.first { $0 >= end / 4 } ?? end / 3
        return Array(stride(from: 0.0, through: end * 0.96, by: step))
    }

    private func nearestTraceIndex(to target: Double) -> Int? {
        guard !trace.isEmpty else { return nil }
        var low = 0
        var high = trace.count - 1
        while low < high {
            let mid = (low + high) / 2
            if trace[mid].elapsedSeconds < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return 0 }
        let prev = trace[low - 1]
        let curr = trace[low]
        return abs(prev.elapsedSeconds - target) <= abs(curr.elapsedSeconds - target) ? low - 1 : low
    }

    private func nearestTracePoint(to target: Double) -> SynchronizedTracePoint? {
        nearestTraceIndex(to: target).map { trace[$0] }
    }

    private func updateScrubbedSecond(_ rawSecond: Double, pinned: Bool) {
        let clamped = min(end, max(0, rawSecond))
        if let current = scrubbedSecond,
           nearestTraceIndex(to: current) == nearestTraceIndex(to: clamped) {
            if isPinnedByTap != pinned {
                isPinnedByTap = pinned
            }
            return
        }
        isPinnedByTap = pinned
        scrubbedSecond = clamped
    }

    private static func paddedDomain(
        values: [Double],
        minimumSpan: Double,
        floorAtZero: Bool,
        topHeadroomRatio: Double = 0.10,
        minimumTopHeadroom: Double = 0
    ) -> ClosedRange<Double> {
        guard let rawMin = values.min(), let rawMax = values.max() else {
            return 0...max(1, minimumSpan)
        }
        let rawSpan = max(0, rawMax - rawMin)
        var lower: Double
        var upper: Double
        if rawSpan >= minimumSpan {
            let bottomPad = rawSpan * 0.12
            let topPad = max(minimumTopHeadroom, rawSpan * topHeadroomRatio)
            lower = rawMin - bottomPad
            upper = rawMax + topPad
        } else {
            let center = (rawMin + rawMax) / 2
            lower = center - minimumSpan / 2
            upper = center + minimumSpan / 2
            let minUpper = rawMax + max(minimumTopHeadroom, rawSpan * topHeadroomRatio)
            if upper < minUpper {
                upper = minUpper
            }
        }
        if floorAtZero && rawMin >= 0 && lower < 0 {
            lower = 0
            upper = max(upper, minimumSpan)
        }
        if upper <= lower {
            upper = lower + max(1, minimumSpan)
        }
        return lower...upper
    }

    private func isPaused(at second: Double, point: SynchronizedTracePoint?) -> Bool {
        if point?.qualityFlag == .paused { return true }
        return pauseBands.contains { $0.contains(second) }
    }

    private func speedMPS(at second: Double, point: SynchronizedTracePoint?) -> Double? {
        if isPaused(at: second, point: point) { return nil }
        let tol = max(speedGapThreshold, speedMPSFallback.binWidth * 0.85)
        if !speedFromWatchFallback {
            return speedMPSFallback.nearestValue(to: second, maxDistance: tol) ?? point?.speedMetersPerSecond
        }
        return speedMPSFallback.nearestValue(to: second, maxDistance: tol)
    }

    private var visibleTrackCount: Int {
        (heart.range != nil ? 1 : 0)
            + (speed.range != nil ? 1 : 0)
            + (cadence.range != nil ? 1 : 0)
            + (grade.range != nil ? 1 : 0)
    }

    private func adjustScrub(_ direction: AccessibilityAdjustmentDirection) {
        let base = scrubbedSecond ?? selected?.elapsedSeconds ?? 0
        let magnitude = max(5.0, (end / 30.0).rounded())
        let step = direction == .increment ? magnitude : -magnitude
        isPinnedByTap = true
        scrubbedSecond = min(end, max(0, base + step))
    }

    var body: some View {
        let bottomTrackID: String? = {
            if grade.range != nil { return "grade" }
            if cadence.range != nil { return "cadence" }
            if speed.range != nil { return "speed" }
            if heart.range != nil { return "heart" }
            return nil
        }()
        let isSingleTrack = visibleTrackCount == 1
        let isScrubbing = scrubbedSecond != nil

        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if !isSingleTrack && visibleTrackCount > 0 {
                readoutHeader
                Divider()
            }

            if heart.range != nil {
                track(
                    heart,
                    "Heart Rate",
                    RunLabTheme.heartRate,
                    unit: "bpm",
                    rangeFractionDigits: 0...0,
                    height: 136,
                    yDomain: heartDomain,
                    yAxisTickCount: 3,
                    work: showIntervalBands,
                    showTimeAxis: bottomTrackID == "heart",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { sec, point in
                        guard !isPaused(at: sec, point: point) else { return nil }
                        let tol = max(15.0, max(heartGapThreshold * 0.5, heart.binWidth * 0.85))
                        return heart.nearestValue(to: sec, maxDistance: tol) ?? point?.heartRateBPM
                    }
                )
            }
            if speed.range != nil {
                track(
                    speed,
                    "Speed",
                    RunLabTheme.speed,
                    unit: units.speedUnitShort,
                    stepped: !speedFromWatchFallback,
                    rangeFractionDigits: 1...1,
                    height: 136,
                    yDomain: speedDomain,
                    yAxisTickCount: 4,
                    work: showIntervalBands,
                    showTimeAxis: bottomTrackID == "speed",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { sec, point in
                        guard !isPaused(at: sec, point: point) else { return nil }
                        return speedMPS(at: sec, point: point).map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
                    }
                )
            }
            if cadence.range != nil {
                track(
                    cadence,
                    "Cadence",
                    RunLabTheme.positiveDelta,
                    unit: "spm",
                    rangeFractionDigits: 0...0,
                    height: 92,
                    yDomain: cadenceDomain,
                    yAxisTickCount: 3,
                    work: false,
                    showTimeAxis: bottomTrackID == "cadence",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { sec, point in
                        guard !isPaused(at: sec, point: point) else { return nil }
                        let tol = max(cadenceGapThreshold, cadence.binWidth * 0.85)
                        return cadence.nearestValue(to: sec, maxDistance: tol)
                    }
                )
            }
            if grade.range != nil {
                track(
                    grade,
                    "Grade",
                    RunLabTheme.incline,
                    unit: "%",
                    stepped: true,
                    rangeFractionDigits: 1...1,
                    height: 88,
                    yDomain: gradeDomain,
                    yAxisTickCount: 3,
                    showTimeAxis: bottomTrackID == "grade",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { sec, point in
                        guard !isPaused(at: sec, point: point) else { return nil }
                        let tol = max(10.0, grade.binWidth * 0.85)
                        return grade.nearestValue(to: sec, maxDistance: tol) ?? point?.inclinePercent
                    }
                )
            }

            if !pauseBands.isEmpty {
                chartLegendFooter
            }
        }
        .monospacedDigit()
        .padding(RunLabSpacing.lg)
        .runLabSurface()
        .sensoryFeedback(.selection, trigger: scrubbedSecond.map { Int($0.rounded()) }) { _, new in
            new != nil
        }
    }

    private var chartLegendFooter: some View {
        HStack(spacing: RunLabSpacing.md) {
            if !pauseBands.isEmpty {
                HStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: 3, height: 3)
                        Circle()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: 3, height: 3)
                    }
                    .accessibilityHidden(true)
                    Text(totalPausedSeconds >= 5
                         ? "Paused (\(RunLabFormatting.formatDuration(seconds: totalPausedSeconds)))"
                         : "Paused")
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    private var readoutHeader: some View {
        let isScrubbing = scrubbedSecond != nil
        let activeSecond = scrubbedSecond ?? selected?.elapsedSeconds ?? 0
        let point = isScrubbing ? selected : nil
        let paused = isScrubbing && isPaused(at: activeSecond, point: point)

        let hrValue: Double? = {
            guard isScrubbing else { return averageHR }
            guard !paused else { return nil }
            let tol = max(15.0, max(heartGapThreshold * 0.5, heart.binWidth * 0.85))
            return heart.nearestValue(to: activeSecond, maxDistance: tol) ?? point?.heartRateBPM
        }()
        let speedValueMPS = isScrubbing ? speedMPS(at: activeSecond, point: point) : averageSpeedMPS
        let cadenceValue: Double? = {
            guard isScrubbing else { return averageCadenceSPM }
            guard !paused else { return nil }
            let tol = max(cadenceGapThreshold, cadence.binWidth * 0.85)
            return cadence.nearestValue(to: activeSecond, maxDistance: tol)
        }()
        let inclineValue: Double? = {
            guard isScrubbing else { return averageIncline }
            guard !paused else { return nil }
            let tol = max(10.0, grade.binWidth * 0.85)
            return grade.nearestValue(to: activeSecond, maxDistance: tol) ?? point?.inclinePercent
        }()
        let scrubbedDistance = isScrubbing
            ? WorkoutTelemetryFormatting.interpolateDistance(at: activeSecond, in: cumulativeDistance)
            : nil

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            ZStack(alignment: .leading) {
                Text("Average")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .opacity(isScrubbing ? 0 : 1)
                    .accessibilityHidden(isScrubbing)

                if isScrubbing {
                    HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                        Text(RunLabFormatting.formatDuration(seconds: activeSecond))
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                            .accessibilityLabel("Elapsed \(Duration.seconds(activeSecond).formatted(.units()))")
                        if let scrubbedDistance, scrubbedDistance > 0 {
                            Text(WorkoutTelemetryFormatting.formatDistance(meters: scrubbedDistance, activity: activity, units: units))
                                .font(.caption.weight(.semibold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if paused {
                            statusPill()
                        }
                        Spacer(minLength: 0)
                        if isPinnedByTap {
                            Button {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, -10)
                            .accessibilityLabel("Clear selection")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: typeSize.isAccessibilitySize ? nil : 24, alignment: .leading)

            let columnCount = max(1, typeSize.isAccessibilitySize ? min(2, visibleTrackCount) : min(4, visibleTrackCount))
            let columns = Array(
                repeating: GridItem(.flexible(), spacing: RunLabSpacing.sm, alignment: .leading),
                count: columnCount
            )
            LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.xs) {
                if speed.range != nil {
                    let label = speedDisplayMode == .speed
                        ? (isScrubbing ? "Speed" : "Avg Speed")
                        : (isScrubbing ? "Pace" : "Avg Pace")
                    paceReading(label, speedValueMPS, RunLabTheme.speed)
                }
                if heart.range != nil {
                    numericReading(isScrubbing ? "HR" : "Avg HR", hrValue, "bpm", RunLabTheme.heartRate, "Heart rate", decimals: 0)
                }
                if cadence.range != nil {
                    numericReading(isScrubbing ? "Cadence" : "Avg Cad", cadenceValue, "spm", RunLabTheme.positiveDelta, "Cadence", decimals: 0)
                }
                if grade.range != nil {
                    numericReading("Grade", inclineValue, "%", RunLabTheme.incline, "Grade", decimals: 1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAdjustableAction(adjustScrub)
        }
    }

    private func statusPill() -> some View {
        HStack(spacing: 3) {
            Image(systemName: "pause.fill")
                .font(.caption2)
                .accessibilityHidden(true)
            Text("Workout Paused")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.secondary.opacity(0.14), in: Capsule())
    }

    private func numericReading(
        _ name: String,
        _ value: Double?,
        _ unit: String,
        _ color: Color,
        _ label: String,
        decimals: Int
    ) -> some View {
        let formatted = value.map { $0.formatted(.number.precision(.fractionLength(decimals))) }
        let isPercent = unit == "%"
        let spokenValue = formatted.map {
            if unit.isEmpty { return $0 }
            return isPercent ? "\($0)%" : "\($0) \(unit)"
        } ?? "unavailable"
        return VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: isPercent ? 0 : 2) {
                Text(formatted.map { isPercent ? "\($0)%" : $0 } ?? "—")
                    .font(.callout.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(formatted != nil ? color : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if formatted != nil && !unit.isEmpty && !isPercent {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityLabel("\(label), \(spokenValue)")
    }

    private func paceReading(_ name: String, _ metersPerSecond: Double?, _ color: Color) -> some View {
        let formatted = metersPerSecond.flatMap {
            WorkoutTelemetryFormatting.formatPaceComponents(metersPerSecond: $0, mode: speedDisplayMode, units: units)
        }
        let spokenTitle = speedDisplayMode == .speed ? "Speed" : "Pace"

        return VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: speedDisplayMode == .speed ? 2 : 0) {
                Text(formatted?.number ?? "—")
                    .font(.callout.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(formatted != nil ? color : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let unit = formatted?.unit {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityLabel("\(spokenTitle), \(formatted.map { "\($0.number) \($0.unit)" } ?? "unavailable")")
    }

    private func track(
        _ data: TelemetryTrack,
        _ label: String,
        _ color: Color,
        unit: String,
        stepped: Bool = false,
        rangeFractionDigits: ClosedRange<Int>,
        height: CGFloat,
        yDomain: ClosedRange<Double>,
        yAxisTickCount: Int = 3,
        work: Bool = false,
        showTimeAxis: Bool = false,
        inlineScrubReadout: Bool = false,
        selectedValue: @escaping (Double, SynchronizedTracePoint?) -> Double?
    ) -> some View {
        let unitSuffix = unit == "%" ? "%" : " \(unit)"
        let activeSecond = scrubbedSecond ?? selected?.elapsedSeconds ?? 0
        let scrubPoint = inlineScrubReadout ? selected : nil
        let paused = inlineScrubReadout && isPaused(at: activeSecond, point: scrubPoint)
        let scrubVal = inlineScrubReadout ? selectedValue(activeSecond, scrubPoint) : nil

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            ZStack(alignment: .leading) {
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let range = data.range {
                        Text("\(range.lowerBound.formatted(.number.precision(.fractionLength(rangeFractionDigits))))–\(range.upperBound.formatted(.number.precision(.fractionLength(rangeFractionDigits))))\(unitSuffix)")
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(inlineScrubReadout ? 0 : 1)
                .accessibilityHidden(inlineScrubReadout)

                if inlineScrubReadout {
                    HStack(alignment: .center, spacing: 8) {
                        Circle()
                            .fill(color)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(RunLabFormatting.formatDuration(seconds: activeSecond))
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if paused {
                            statusPill()
                        } else if let scrubVal {
                            let formatted = scrubVal.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                            Text("\(formatted)\(unitSuffix)")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(color)
                                .lineLimit(1)
                        } else {
                            Text("—")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if isPinnedByTap {
                            Button {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, -10)
                            .accessibilityLabel("Clear selection")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: typeSize.isAccessibilitySize ? nil : 24, alignment: .leading)
            plot(
                data,
                title: label,
                stepped: stepped,
                unit: unit,
                rangeFractionDigits: rangeFractionDigits,
                color: color,
                height: height,
                yDomain: yDomain,
                yAxisTickCount: yAxisTickCount,
                work: work,
                showTimeAxis: showTimeAxis,
                selectedValue: selectedValue
            )
        }
    }

    private func plot(
        _ data: TelemetryTrack,
        title: String,
        stepped: Bool,
        unit: String,
        rangeFractionDigits: ClosedRange<Int>,
        color: Color,
        height: CGFloat,
        yDomain: ClosedRange<Double>,
        yAxisTickCount: Int,
        work: Bool,
        showTimeAxis: Bool,
        selectedValue: @escaping (Double, SynchronizedTracePoint?) -> Double?
    ) -> some View {
        let unitSuffix = unit == "%" ? "%" : " \(unit)"
        let summaryLabel: String = {
            if let range = data.range {
                let low = range.lowerBound.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                let high = range.upperBound.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                return "\(title), \(low) to \(high)\(unitSuffix)."
            }
            return "\(title) chart."
        }()
        let axisFractionDigits: ClosedRange<Int> = rangeFractionDigits == 0...0 ? 0...0 : 0...1
        let isScrubbing = scrubbedSecond != nil
        let activeSecond = scrubbedSecond ?? selected?.elapsedSeconds ?? 0
        let scrubPoint = isScrubbing ? selected : nil
        let scrubY = isScrubbing ? selectedValue(activeSecond, scrubPoint) : nil
        let capsuleWidth: CGFloat = {
            if data.samples.count <= 20 || data.effectiveBins < 45 { return 3.2 }
            if data.effectiveBins < 68 { return 2.7 }
            return 2.3
        }()

        return Chart {
            if work {
                ForEach(intervals) { interval in
                    RectangleMark(
                        xStart: .value("Start", interval.startOffsetSeconds),
                        xEnd: .value("End", interval.endOffsetSeconds)
                    )
                    .foregroundStyle(RunLabTheme.speed.opacity(0.08))
                }
            }
            ForEach(pauseBaselineSeconds.indices, id: \.self) { i in
                PointMark(
                    x: .value("Pause", pauseBaselineSeconds[i]),
                    y: .value("Baseline", yDomain.lowerBound)
                )
                .foregroundStyle(Color.secondary.opacity(0.45))
                .symbolSize(5)
                .accessibilityHidden(true)
            }
            ForEach(data.samples) { sample in
                if stepped && sample.segmentCount > 1 {
                    LineMark(
                        x: .value("Time", sample.second),
                        y: .value("Value", sample.value),
                        series: .value("Segment", sample.segment)
                    )
                    .interpolationMethod(.stepCenter)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                } else if sample.isRangeCapsule {
                    RuleMark(
                        x: .value("Time", sample.second),
                        yStart: .value("Low", sample.low),
                        yEnd: .value("High", sample.high)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: capsuleWidth, lineCap: .round))
                } else {
                    PointMark(
                        x: .value("Time", sample.second),
                        y: .value("Value", sample.value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(capsuleWidth * capsuleWidth)
                }
            }
            if isScrubbing {
                RuleMark(x: .value("Time", activeSecond))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
                if let scrubY {
                    PointMark(
                        x: .value("Time", activeSecond),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(color.opacity(0.28))
                    .symbolSize(140)

                    PointMark(
                        x: .value("Time", activeSecond),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(76)

                    PointMark(
                        x: .value("Time", activeSecond),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(color)
                    .symbolSize(36)
                }
            }
        }
        .chartXScale(domain: 0...end, range: .plotDimension(startPadding: 9, endPadding: 9))
        .chartYScale(domain: yDomain, range: .plotDimension(startPadding: 9, endPadding: 9))
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: yAxisTickCount)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75))
                    .foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(axisFractionDigits))))
                            .font(.caption2)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartXAxis {
            if showTimeAxis {
                AxisMarks(values: xAxisTicks) { value in
                    AxisValueLabel {
                        if let second = value.as(Double.self) {
                            Text(RunLabFormatting.formatDuration(seconds: second))
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                #if canImport(UIKit)
                HoldScrubOverlay(
                    isInPlot: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return false }
                        let frame = geo[plotFrame]
                        return (frame.minX...frame.maxX).contains(locationX)
                    },
                    onTap: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(locationX) else { return }
                        let x = locationX - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            let clamped = min(end, max(0, second))
                            if isPinnedByTap, let current = scrubbedSecond, abs(current - clamped) < max(2, end * 0.03) {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } else {
                                updateScrubbedSecond(clamped, pinned: true)
                            }
                        }
                    },
                    onScrub: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(locationX) else { return }
                        let x = locationX - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            updateScrubbedSecond(second, pinned: false)
                        }
                    },
                    onEnd: {
                        if !isPinnedByTap {
                            scrubbedSecond = nil
                        }
                    }
                )
                #else
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(location.x) else { return }
                        let x = location.x - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            let clamped = min(end, max(0, second))
                            if isPinnedByTap, let current = scrubbedSecond, abs(current - clamped) < max(2, end * 0.03) {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } else {
                                updateScrubbedSecond(clamped, pinned: true)
                            }
                        }
                    }
                    .gesture(
                        LongPressGesture(minimumDuration: 0.14)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                            .onChanged { value in
                                guard case let .second(true, drag) = value,
                                      let location = drag?.location,
                                      let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                guard (frame.minX...frame.maxX).contains(location.x) else { return }
                                let x = location.x - frame.origin.x
                                if let second = proxy.value(atX: x, as: Double.self) {
                                    updateScrubbedSecond(second, pinned: false)
                                }
                            }
                            .onEnded { _ in
                                if !isPinnedByTap {
                                    scrubbedSecond = nil
                                }
                            }
                    )
                #endif
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summaryLabel)
        .accessibilityAdjustableAction(adjustScrub)
    }
}

#if canImport(UIKit)
struct HoldScrubOverlay: UIViewRepresentable {
    let isInPlot: (CGFloat) -> Bool
    let onTap: (CGFloat) -> Void
    let onScrub: (CGFloat) -> Void
    let onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isInPlot: isInPlot, onTap: onTap, onScrub: onScrub, onEnd: onEnd)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator

        let press = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePress(_:))
        )
        press.minimumPressDuration = 0.20
        press.allowableMovement = 10
        press.cancelsTouchesInView = true
        press.delegate = context.coordinator

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator

        context.coordinator.panRecognizer = pan
        context.coordinator.pressRecognizer = press
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isInPlot = isInPlot
        context.coordinator.onTap = onTap
        context.coordinator.onScrub = onScrub
        context.coordinator.onEnd = onEnd
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.unlockScrollView()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isInPlot: (CGFloat) -> Bool
        var onTap: (CGFloat) -> Void
        var onScrub: (CGFloat) -> Void
        var onEnd: () -> Void
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var pressRecognizer: UILongPressGestureRecognizer?
        private weak var lockedScrollView: UIScrollView?
        private var isPanActive = false
        private var isPressActive = false

        init(
            isInPlot: @escaping (CGFloat) -> Bool,
            onTap: @escaping (CGFloat) -> Void,
            onScrub: @escaping (CGFloat) -> Void,
            onEnd: @escaping () -> Void
        ) {
            self.isInPlot = isInPlot
            self.onTap = onTap
            self.onScrub = onScrub
            self.onEnd = onEnd
        }

        private func enclosingScrollView(from view: UIView) -> UIScrollView? {
            var current: UIView? = view.superview
            while let ancestor = current {
                if let scrollView = ancestor as? UIScrollView {
                    return scrollView
                }
                current = ancestor.superview
            }
            return nil
        }

        private func lockScrollView(from view: UIView) {
            guard lockedScrollView == nil, let scrollView = enclosingScrollView(from: view) else { return }
            if scrollView.isScrollEnabled {
                scrollView.isScrollEnabled = false
                lockedScrollView = scrollView
            }
        }

        func unlockScrollView() {
            isPanActive = false
            isPressActive = false
            lockedScrollView?.isScrollEnabled = true
            lockedScrollView = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view = gestureRecognizer.view else { return false }
            if let window = view.window, gestureRecognizer.location(in: window).x < 28 {
                return false
            }
            let localX = gestureRecognizer.location(in: view).x
            guard isInPlot(localX) else { return false }
            if let scrollView = enclosingScrollView(from: view),
               scrollView.isDragging || scrollView.isDecelerating {
                return false
            }
            if let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: view)
                return abs(velocity.x) > abs(velocity.y) * 1.1
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if otherGestureRecognizer.view is UIScrollView {
                return false
            }
            return (gestureRecognizer === pressRecognizer && otherGestureRecognizer === panRecognizer)
                || (gestureRecognizer === panRecognizer && otherGestureRecognizer === pressRecognizer)
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let view = recognizer.view,
                  !isPanActive,
                  !isPressActive else { return }
            onTap(recognizer.location(in: view).x)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPanActive = true
                lockScrollView(from: view)
                onScrub(recognizer.location(in: view).x)
            case .changed:
                if isPanActive {
                    onScrub(recognizer.location(in: view).x)
                }
            case .ended, .cancelled, .failed:
                guard isPanActive else { return }
                isPanActive = false
                if !isPressActive {
                    unlockScrollView()
                    onEnd()
                }
            default:
                break
            }
        }

        @objc func handlePress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPressActive = true
                lockScrollView(from: view)
                onScrub(recognizer.location(in: view).x)
            case .changed:
                if isPressActive {
                    onScrub(recognizer.location(in: view).x)
                }
            case .ended, .cancelled, .failed:
                guard isPressActive else { return }
                isPressActive = false
                if !isPanActive {
                    unlockScrollView()
                    onEnd()
                }
            default:
                break
            }
        }
    }
}
#endif
