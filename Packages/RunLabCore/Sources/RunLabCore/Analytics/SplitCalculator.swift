import Foundation

public struct WorkoutSplit: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var startOffsetSeconds: TimeInterval
    public var endOffsetSeconds: TimeInterval
    public var durationSeconds: TimeInterval
    public var distanceMeters: Double
    public var isPartial: Bool
    public var averageSpeedMetersPerSecond: Double?
    public var averageInclinePercent: Double?
    public var averageHeartRateBPM: Double?
    public var peakHeartRateBPM: Double?
    public var pausedDurationSeconds: TimeInterval
    public var gapDurationSeconds: TimeInterval
    public var provenance: MeasurementProvenance

    public var hasPause: Bool { pausedDurationSeconds > 0 }
    public var hasGap: Bool { gapDurationSeconds > 0 }
    public var range: ClosedRange<Double> { startOffsetSeconds...max(startOffsetSeconds, endOffsetSeconds) }

    public init(
        index: Int,
        startOffsetSeconds: TimeInterval,
        endOffsetSeconds: TimeInterval,
        durationSeconds: TimeInterval,
        distanceMeters: Double,
        isPartial: Bool,
        averageSpeedMetersPerSecond: Double?,
        averageInclinePercent: Double? = nil,
        averageHeartRateBPM: Double? = nil,
        peakHeartRateBPM: Double? = nil,
        pausedDurationSeconds: TimeInterval = 0,
        gapDurationSeconds: TimeInterval = 0,
        provenance: MeasurementProvenance
    ) {
        self.index = index
        self.startOffsetSeconds = startOffsetSeconds
        self.endOffsetSeconds = endOffsetSeconds
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.isPartial = isPartial
        self.averageSpeedMetersPerSecond = averageSpeedMetersPerSecond
        self.averageInclinePercent = averageInclinePercent
        self.averageHeartRateBPM = averageHeartRateBPM
        self.peakHeartRateBPM = peakHeartRateBPM
        self.pausedDurationSeconds = pausedDurationSeconds
        self.gapDurationSeconds = gapDurationSeconds
        self.provenance = provenance
    }
}

public struct WorkoutSplitsResult: Codable, Sendable, Equatable {
    public var unit: UnitPreference
    public var splitDistanceMeters: Double
    public var splits: [WorkoutSplit]
    public var provenance: MeasurementProvenance
    public var recordedDistanceMeters: Double
    public var expectedTotalDistanceMeters: Double?
    public var hasAnyPauses: Bool
    public var hasAnyGaps: Bool
    public var isIncompleteCoverage: Bool
    public var note: String?

    public init(
        unit: UnitPreference,
        splitDistanceMeters: Double,
        splits: [WorkoutSplit],
        provenance: MeasurementProvenance,
        recordedDistanceMeters: Double,
        expectedTotalDistanceMeters: Double? = nil,
        hasAnyPauses: Bool = false,
        hasAnyGaps: Bool = false,
        isIncompleteCoverage: Bool = false,
        note: String? = nil
    ) {
        self.unit = unit
        self.splitDistanceMeters = splitDistanceMeters
        self.splits = splits
        self.provenance = provenance
        self.recordedDistanceMeters = recordedDistanceMeters
        self.expectedTotalDistanceMeters = expectedTotalDistanceMeters
        self.hasAnyPauses = hasAnyPauses
        self.hasAnyGaps = hasAnyGaps
        self.isIncompleteCoverage = isIncompleteCoverage
        self.note = note
    }
}

public enum SplitCalculator: Sendable {
    public static let minimumPartialDistanceMeters: Double = 10.0
    private static let distanceEpsilonMeters: Double = 1e-6
    private static let inclineCoverageThreshold: Double = 0.90
    private static let incompleteCoverageRatio: Double = 0.90

    private struct DistanceSpan: Sendable {
        let start: Date
        let end: Date
        let meters: Double
        let grade: Double?

        var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    }

    private struct SplitAccumulator {
        var start: Date?
        var end: Date?
        var durationSeconds: TimeInterval = 0
        var distanceMeters: Double = 0
        var gradeTime: TimeInterval = 0
        var gradeWeightedSum: Double = 0
        var pausedSeconds: TimeInterval = 0
        var gapSeconds: TimeInterval = 0
        var activeSlices: [TimeIntervalWindow] = []
        var lastSpanEnd: Date?

        mutating func addGapIfNeeded(
            before newStart: Date,
            pauseWindows: [TimeIntervalWindow],
            gapToleranceSeconds: TimeInterval
        ) {
            guard let prevEnd = lastSpanEnd, newStart > prevEnd else { return }
            let gapWindow = TimeIntervalWindow(start: prevEnd, end: newStart)
            let pauseOverlap = pauseWindows.reduce(0.0) { $0 + $1.overlapDuration(with: gapWindow) }
            if self.start != nil && pauseOverlap > 0.001 {
                pausedSeconds += pauseOverlap
            }
            let unpausedWindows = SourceDeduplicator.subtractWindows(from: [gapWindow], removing: pauseWindows)
            let unpaused = unpausedWindows.reduce(0.0) { $0 + $1.duration }
            if unpaused > gapToleranceSeconds {
                if self.start != nil {
                    gapSeconds += unpaused
                }
            } else {
                for slice in unpausedWindows {
                    if self.start == nil { self.start = slice.start }
                    self.end = slice.end
                    durationSeconds += slice.duration
                    appendActiveSlice(slice)
                }
            }
            lastSpanEnd = newStart
        }

        mutating func append(start: Date, end: Date, meters: Double, grade: Double?) {
            let dt = max(0, end.timeIntervalSince(start))
            guard dt > 0 || meters > 0 else { return }
            if self.start == nil { self.start = start }
            self.end = end
            durationSeconds += dt
            distanceMeters += meters
            if let grade, grade.isFinite, dt > 0 {
                gradeTime += dt
                gradeWeightedSum += grade * dt
            }
            if dt > 0 {
                appendActiveSlice(TimeIntervalWindow(start: start, end: end))
            }
            lastSpanEnd = end
        }

        private mutating func appendActiveSlice(_ slice: TimeIntervalWindow) {
            guard slice.duration > 0 else { return }
            if let last = activeSlices.last, abs(last.end.timeIntervalSince(slice.start)) < 1e-6 {
                activeSlices[activeSlices.count - 1].end = slice.end
            } else {
                activeSlices.append(slice)
            }
        }
    }

    public static func splitDistanceMeters(for units: UnitPreference) -> Double {
        units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
    }

    /// Computes sequential distance splits from the single highest-fidelity time-series source
    /// available for the session. Returns `nil` when the activity does not use mile/km splits
    /// or when no recorded time-series distance/speed data exists (never fabricates splits
    /// from a summary total alone).
    public static func compute(
        session: MatchedRunSession,
        units: UnitPreference
    ) -> WorkoutSplitsResult? {
        guard session.activity.usesDistance,
              session.activity != .swimming,
              session.activity != .other("Rowing") else {
            return nil
        }

        let targetMeters = splitDistanceMeters(for: units)
        guard targetMeters.isFinite, targetMeters > 0 else { return nil }

        let data = RunData(session)
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        guard let source = selectSource(session: session, data: data) else {
            return nil
        }

        var totalRecorded = source.spans.reduce(0.0) { $0 + $1.meters }
        guard totalRecorded.isFinite, totalRecorded >= minimumPartialDistanceMeters else {
            return nil
        }

        var finished: [(acc: SplitAccumulator, isPartial: Bool)] = []
        let coversWatchDistance = source.provenance == .watchMeasured &&
            source.expectedTotalDistanceMeters.map { abs($0 - totalRecorded) < 0.01 } == true &&
            abs(data.windows.reduce(0.0) { $0 + $1.duration } - session.activeDurationSeconds) < 0.01
        var current = SplitAccumulator(lastSpanEnd: coversWatchDistance ? data.windows.first?.start : nil)

        for span in source.spans {
            let spanDuration = span.duration
            guard spanDuration > 0, span.meters.isFinite, span.meters >= 0 else { continue }

            current.addGapIfNeeded(
                before: span.start,
                pauseWindows: data.pauses,
                gapToleranceSeconds: source.gapToleranceSeconds
            )

            var cursor = span.start
            var remainingMeters = span.meters
            var remainingSeconds = spanDuration

            if remainingMeters <= 0 {
                current.append(start: cursor, end: span.end, meters: 0, grade: span.grade)
                continue
            }

            while remainingMeters > distanceEpsilonMeters {
                let neededMeters = max(0, targetMeters - current.distanceMeters)
                if remainingMeters >= neededMeters - distanceEpsilonMeters {
                    let fraction = neededMeters / remainingMeters
                    let clampedFraction = min(1.0, max(0.0, fraction))
                    let sliceSeconds = remainingSeconds * clampedFraction
                    let sliceEnd = clampedFraction >= 1.0 - 1e-12
                        ? span.end
                        : cursor.addingTimeInterval(sliceSeconds)
                    let emittedMeters = min(remainingMeters, neededMeters)

                    current.append(start: cursor, end: sliceEnd, meters: emittedMeters, grade: span.grade)
                    finished.append((acc: current, isPartial: false))
                    current = SplitAccumulator(lastSpanEnd: sliceEnd)

                    cursor = sliceEnd
                    remainingMeters -= emittedMeters
                    remainingSeconds = max(0, remainingSeconds - sliceSeconds)
                } else {
                    current.append(start: cursor, end: span.end, meters: remainingMeters, grade: span.grade)
                    break
                }
            }
        }

        if coversWatchDistance, let end = data.windows.last?.end {
            if current.distanceMeters > 0 {
                current.addGapIfNeeded(before: end, pauseWindows: data.pauses, gapToleranceSeconds: .infinity)
            } else if !finished.isEmpty {
                finished[finished.count - 1].acc.addGapIfNeeded(before: end, pauseWindows: data.pauses, gapToleranceSeconds: .infinity)
            }
        }

        if finished.isEmpty, session.healthKitWorkout == nil, session.treadmillSession?.captureMode == .ftmsLive,
           let measured = source.expectedTotalDistanceMeters, measured >= minimumPartialDistanceMeters,
           measured < targetMeters, current.gapSeconds == 0, data.unobservedSeconds < 0.001,
           abs(current.durationSeconds - session.activeDurationSeconds) < 0.001 {
            current.distanceMeters = measured
            current.durationSeconds = session.activeDurationSeconds
            totalRecorded = measured
        }

        if current.distanceMeters >= minimumPartialDistanceMeters {
            finished.append((acc: current, isPartial: true))
        }

        guard !finished.isEmpty else { return nil }

        let hearts = data.hearts
        var hrCursor = 0
        var splits: [WorkoutSplit] = []
        splits.reserveCapacity(finished.count)

        for (offset, item) in finished.enumerated() {
            let acc = item.acc
            guard let start = acc.start, let end = acc.end else { continue }
            let isLast = offset == finished.count - 1

            var hrSum = 0.0
            var hrCount = 0
            var hrPeak: Double?

            for (sliceIdx, slice) in acc.activeSlices.enumerated() {
                let includeEnd = isLast && sliceIdx == acc.activeSlices.count - 1
                while hrCursor < hearts.count && hearts[hrCursor].timestamp < slice.start {
                    hrCursor += 1
                }
                while hrCursor < hearts.count {
                    let sample = hearts[hrCursor]
                    let inside = includeEnd ? (sample.timestamp <= slice.end) : (sample.timestamp < slice.end)
                    guard inside else { break }
                    hrSum += sample.bpm
                    hrCount += 1
                    hrPeak = max(hrPeak ?? sample.bpm, sample.bpm)
                    hrCursor += 1
                }
            }

            let distance = item.isPartial ? acc.distanceMeters : targetMeters
            let activeDuration = acc.durationSeconds
            let avgSpeed = (activeDuration > 0 && distance.isFinite) ? (distance / activeDuration) : nil
            let validSpeed = avgSpeed.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let avgGrade: Double? = (activeDuration > 0 && acc.gradeTime >= activeDuration * inclineCoverageThreshold)
                ? (acc.gradeWeightedSum / acc.gradeTime)
                : nil

            splits.append(
                WorkoutSplit(
                    index: offset + 1,
                    startOffsetSeconds: max(0, start.timeIntervalSince(origin)),
                    endOffsetSeconds: max(0, end.timeIntervalSince(origin)),
                    durationSeconds: activeDuration,
                    distanceMeters: distance,
                    isPartial: item.isPartial,
                    averageSpeedMetersPerSecond: validSpeed,
                    averageInclinePercent: avgGrade,
                    averageHeartRateBPM: hrCount > 0 ? (hrSum / Double(hrCount)) : nil,
                    peakHeartRateBPM: hrPeak,
                    pausedDurationSeconds: acc.pausedSeconds,
                    gapDurationSeconds: acc.gapSeconds,
                    provenance: source.provenance
                )
            )
        }

        guard !splits.isEmpty else { return nil }

        let hasAnyPauses = splits.contains(where: \.hasPause)
        let hasAnyGaps = splits.contains(where: \.hasGap)
        let expected = source.expectedTotalDistanceMeters
        let shortOfExpected = expected.map { $0 > 0 && totalRecorded < $0 * incompleteCoverageRatio } ?? false
        let isIncomplete = shortOfExpected || hasAnyGaps

        let note: String? = {
            if shortOfExpected && hasAnyGaps {
                return "Some distance data is missing; gaps were skipped rather than estimated."
            }
            if hasAnyGaps {
                return "Includes signal gaps; no distance was added during missing data."
            }
            if shortOfExpected {
                return "Splits cover part of the recorded distance; missing segments were not estimated."
            }
            if source.provenance == .watchMeasured && session.treadmillSession?.manualEntry != nil {
                return "Splits use Apple Watch samples; manual console distance has no per-second timing."
            }
            return nil
        }()

        return WorkoutSplitsResult(
            unit: units,
            splitDistanceMeters: targetMeters,
            splits: splits,
            provenance: source.provenance,
            recordedDistanceMeters: totalRecorded,
            expectedTotalDistanceMeters: expected,
            hasAnyPauses: hasAnyPauses,
            hasAnyGaps: hasAnyGaps,
            isIncompleteCoverage: isIncomplete,
            note: note
        )
    }

    private struct SelectedSource {
        let spans: [DistanceSpan]
        let provenance: MeasurementProvenance
        let expectedTotalDistanceMeters: Double?
        let gapToleranceSeconds: TimeInterval
    }

    private static func selectSource(session: MatchedRunSession, data: RunData) -> SelectedSource? {
        if let belt = session.treadmillSession {
            let beltSpans = data.spans.map {
                DistanceSpan(start: $0.start, end: $0.end, meters: $0.meters, grade: $0.grade)
            }
            let beltDistance = beltSpans.reduce(0.0) { $0 + $1.meters }
            if beltDistance >= minimumPartialDistanceMeters {
                let expected = (belt.totalDistanceMeters ?? belt.manualEntry?.totalDistanceMeters)
                    .flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }
                return SelectedSource(
                    spans: beltSpans,
                    provenance: belt.totalDistanceProvenance,
                    expectedTotalDistanceMeters: expected,
                    gapToleranceSeconds: 0.5
                )
            }
        }

        guard let watch = session.healthKitWorkout else { return nil }
        let expectedWatch = watch.watchTotalDistanceMeters.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }

        let watchDistSpans = extractWatchDistanceSpans(
            samples: watch.watchDistanceSamples,
            preferredSource: watch.source,
            workoutWindow: watch.window,
            activeWindows: data.windows
        )
        if watchDistSpans.reduce(0.0, { $0 + $1.meters }) >= minimumPartialDistanceMeters {
            return SelectedSource(
                spans: watchDistSpans,
                provenance: .watchMeasured,
                expectedTotalDistanceMeters: expectedWatch,
                gapToleranceSeconds: .infinity
            )
        }

        if session.isRun {
            let speedSpans = extractWatchSpeedSpans(
                samples: watch.watchRunningSpeedSamples,
                preferredSource: watch.source,
                workoutWindow: watch.window,
                activeWindows: data.windows
            )
            if speedSpans.reduce(0.0, { $0 + $1.meters }) >= minimumPartialDistanceMeters {
                return SelectedSource(
                    spans: speedSpans,
                    provenance: .watchMeasured,
                    expectedTotalDistanceMeters: expectedWatch,
                    gapToleranceSeconds: .infinity
                )
            }
        }

        return nil
    }

    public static func watchDistanceIntervals(_ watch: HealthKitWorkoutRecord, pauses: [TimeIntervalWindow]) -> [QuantityIntervalSample] {
        let active = SourceDeduplicator.subtractWindows(from: [watch.window], removing: pauses)
        return extractWatchDistanceSpans(samples: watch.watchDistanceSamples, preferredSource: watch.source,
                                         workoutWindow: watch.window, activeWindows: active).map {
            QuantityIntervalSample(start: $0.start, end: $0.end, value: $0.meters)
        }
    }

    public static func watchSegmentMetrics(_ watch: HealthKitWorkoutRecord, activeWindows: [TimeIntervalWindow]) -> (meters: Double?, speed: Double?) {
        let duration = activeWindows.reduce(0.0) { $0 + $1.duration }
        guard duration > 0 else { return (nil, nil) }
        func coveredMeters(_ spans: [DistanceSpan]) -> Double? {
            guard spans.reduce(0.0, { $0 + $1.duration }) >= duration - 0.000001 else { return nil }
            let meters = spans.reduce(0.0) { $0 + $1.meters }
            return meters.isFinite && meters > 0 ? meters : nil
        }
        let distances = extractWatchDistanceSpans(samples: watch.watchDistanceSamples, preferredSource: watch.source,
                                                   workoutWindow: watch.window, activeWindows: activeWindows)
        if let meters = coveredMeters(distances) { return (meters, meters / duration) }
        guard (watch.activity ?? .running) == .running else { return (nil, nil) }
        let speeds = extractWatchSpeedSpans(samples: watch.watchRunningSpeedSamples, preferredSource: watch.source,
                                            workoutWindow: watch.window, activeWindows: activeWindows)
        return (nil, coveredMeters(speeds).map { $0 / duration })
    }

    private static func extractWatchDistanceSpans(
        samples: [QuantityIntervalSample],
        preferredSource: SampleSourceMetadata,
        workoutWindow: TimeIntervalWindow,
        activeWindows: [TimeIntervalWindow]
    ) -> [DistanceSpan] {
        guard !samples.isEmpty, !activeWindows.isEmpty else { return [] }
        let selected = SourceDeduplicator.selectSingleSourceSamples(
            samples,
            preferredSource: preferredSource,
            workoutWindow: workoutWindow
        ).selectedSamples

        var spans: [DistanceSpan] = []
        var consumedThrough: Date?

        for sample in selected {
            let fullDuration = sample.duration
            guard fullDuration > 0, sample.value.isFinite, sample.value >= 0 else { continue }
            let start = max(sample.start, consumedThrough ?? sample.start)
            guard sample.end > start else { continue }
            let sampleWindow = TimeIntervalWindow(start: start, end: sample.end)

            for active in activeWindows where active.intersects(sampleWindow) {
                let s = max(sampleWindow.start, active.start)
                let e = min(sampleWindow.end, active.end)
                let dt = e.timeIntervalSince(s)
                guard dt > 0 else { continue }
                let meters = sample.value * (dt / fullDuration)
                guard meters.isFinite, meters >= 0 else { continue }
                spans.append(DistanceSpan(start: s, end: e, meters: meters, grade: nil))
            }
            consumedThrough = sample.end
        }
        return spans
    }

    private static func extractWatchSpeedSpans(
        samples: [QuantityIntervalSample],
        preferredSource: SampleSourceMetadata,
        workoutWindow: TimeIntervalWindow,
        activeWindows: [TimeIntervalWindow]
    ) -> [DistanceSpan] {
        guard !samples.isEmpty, !activeWindows.isEmpty else { return [] }
        let selected = SourceDeduplicator.selectSingleSourceSamples(
            samples,
            preferredSource: preferredSource,
            workoutWindow: workoutWindow
        ).selectedSamples

        var spans: [DistanceSpan] = []
        var consumedThrough: Date?

        for sample in selected {
            let fullDuration = sample.duration
            guard fullDuration > 0, sample.value.isFinite, sample.value >= 0, sample.value <= 12.0 else { continue }
            let start = max(sample.start, consumedThrough ?? sample.start)
            guard sample.end > start else { continue }
            let sampleWindow = TimeIntervalWindow(start: start, end: sample.end)

            for active in activeWindows where active.intersects(sampleWindow) {
                let s = max(sampleWindow.start, active.start)
                let e = min(sampleWindow.end, active.end)
                let dt = e.timeIntervalSince(s)
                guard dt > 0 else { continue }
                let meters = sample.value * dt
                guard meters.isFinite, meters >= 0 else { continue }
                spans.append(DistanceSpan(start: s, end: e, meters: meters, grade: nil))
            }
            consumedThrough = sample.end
        }
        return spans
    }
}
