import Foundation

public struct ObservedMaxHeartRateSuggestion: Sendable, Equatable {
    public let bpm: Int
    public let sessionID: UUID
    public let date: Date
    public let sustainedSeconds: Int

    public init(bpm: Int, sessionID: UUID, date: Date, sustainedSeconds: Int) {
        self.bpm = bpm
        self.sessionID = sessionID
        self.date = date
        self.sustainedSeconds = sustainedSeconds
    }
}

public enum ObservedMaxHeartRateDetector: Sendable {
    public static let minimumSustainedSeconds: TimeInterval = 15
    public static let maximumSampleGapSeconds: TimeInterval = 10
    public static let minimumAboveBaselineBPM = 3
    public static let cadenceLockToleranceBPM = 3.0

    public static func suggest(
        sessions: [MatchedRunSession],
        profile: UserPhysiologyProfile,
        dismissedBPM: Int? = nil
    ) -> ObservedMaxHeartRateSuggestion? {
        guard let baseline = profile.resolvedMaxHeartRate()?.bpm else { return nil }
        let thresholdBPM = max(Int(baseline.rounded()) + minimumAboveBaselineBPM, (dismissedBPM ?? 0) + 1)
        var best: ObservedMaxHeartRateSuggestion?

        for session in sessions where !session.isDemo {
            guard let watch = session.healthKitWorkout,
                  watch.heartRateSamples.count >= 3 else { continue }
            let pauses = SourceDeduplicator.mergedWindows(watch.pauseIntervals)
            let active = SourceDeduplicator.subtractWindows(from: [watch.window], removing: pauses)
            guard !active.isEmpty else { continue }

            let validSamples = watch.heartRateSamples
                .filter { sample in
                    sample.bpm.isFinite &&
                    (130...230).contains(sample.bpm) &&
                    active.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
                }
                .sorted { $0.timestamp < $1.timestamp }
            guard validSamples.count >= 3 else { continue }

            let steps = BiomechanicsAnalyzer.singleSourceSteps(for: watch, activeWindows: active, pauses: pauses)
            var segments: [[HeartRateSample]] = []
            var current: [HeartRateSample] = [validSamples[0]]
            for sample in validSamples.dropFirst() {
                let prev = current[current.count - 1]
                let gap = sample.timestamp.timeIntervalSince(prev.timestamp)
                let crossedPause = pauses.contains { $0.start >= prev.timestamp && $0.start < sample.timestamp }
                if gap > maximumSampleGapSeconds || crossedPause {
                    if current.count >= 3 { segments.append(current) }
                    current = [sample]
                } else {
                    current.append(sample)
                }
            }
            if current.count >= 3 { segments.append(current) }

            for segment in segments {
                var endIdx = 0
                for startIdx in segment.indices {
                    while endIdx + 1 < segment.count &&
                          segment[endIdx].timestamp.timeIntervalSince(segment[startIdx].timestamp) < minimumSustainedSeconds {
                        endIdx += 1
                    }
                    let span = segment[endIdx].timestamp.timeIntervalSince(segment[startIdx].timestamp)
                    guard span >= minimumSustainedSeconds, endIdx - startIdx + 1 >= 3 else { continue }
                    let slice = segment[startIdx...endIdx]
                    let bpmValues = slice.map(\.bpm)
                    guard Set(slice.map(\.timestamp)).count >= 3,
                          let floor = bpmValues.min() else { continue }
                    let bpm = Int(floor.rounded())
                    guard bpm >= thresholdBPM, bpm <= 230 else { continue }

                    if isCadenceLocked(windowStart: segment[startIdx].timestamp,
                                       windowEnd: segment[endIdx].timestamp,
                                       bpmValues: bpmValues,
                                       steps: steps,
                                       watch: watch,
                                       active: active,
                                       pauses: pauses) {
                        continue
                    }

                    let candidate = ObservedMaxHeartRateSuggestion(
                        bpm: bpm,
                        sessionID: session.id,
                        date: watch.startDate,
                        sustainedSeconds: Int(span)
                    )
                    if let currentBest = best {
                        if candidate.bpm > currentBest.bpm ||
                            (candidate.bpm == currentBest.bpm && candidate.date > currentBest.date) {
                            best = candidate
                        }
                    } else {
                        best = candidate
                    }
                }
            }
        }
        return best
    }

    private static func isCadenceLocked(
        windowStart: Date,
        windowEnd: Date,
        bpmValues: [Double],
        steps: [QuantityIntervalSample],
        watch: HealthKitWorkoutRecord,
        active: [TimeIntervalWindow],
        pauses: [TimeIntervalWindow]
    ) -> Bool {
        let span = windowEnd.timeIntervalSince(windowStart)
        guard span > 0, let meanBPM = bpmValues.runMean, let minBPM = bpmValues.min() else {
            return false
        }
        let stepGroups: [[QuantityIntervalSample]]
        if !steps.isEmpty {
            stepGroups = [steps]
        } else {
            let candidates = watch.stepCountSamples.filter { sample in
                sample.source != nil && sample.value > 0 && sample.value.isFinite &&
                active.contains { $0.intersects(.init(start: sample.start, end: sample.end)) }
            }
            stepGroups = Dictionary(grouping: candidates) { $0.source! }.values.map { group in
                let sorted = group.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
                let unique = SourceDeduplicator.nonOverlapping(sorted, cumulative: true)
                guard !pauses.isEmpty else { return unique }
                return unique.flatMap { sample -> [QuantityIntervalSample] in
                    guard sample.duration > 0 else { return [sample] }
                    let window = TimeIntervalWindow(start: sample.start, end: sample.end)
                    return SourceDeduplicator.subtractWindows(from: [window], removing: pauses).map {
                        QuantityIntervalSample(start: $0.start, end: $0.end, value: sample.value * ($0.duration / sample.duration), source: sample.source)
                    }
                }
            }
        }
        for group in stepGroups {
            var covered = 0.0
            var totalSteps = 0.0
            for sample in group where sample.duration > 0 {
                let start = max(windowStart, sample.start)
                let end = min(windowEnd, sample.end)
                let overlap = end.timeIntervalSince(start)
                guard overlap > 0 else { continue }
                covered += overlap
                totalSteps += sample.value * (overlap / sample.duration)
            }
            guard covered >= span * 0.5 else { continue }
            let cadenceSPM = totalSteps / covered * 60.0
            if abs(meanBPM - cadenceSPM) <= cadenceLockToleranceBPM ||
                abs(minBPM - cadenceSPM) <= cadenceLockToleranceBPM {
                return true
            }
        }
        return false
    }
}
