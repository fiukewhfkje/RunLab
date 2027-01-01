import Foundation

public enum BiomechanicsAnalyzer: Sendable {
    public static func analyze(session: MatchedRunSession) -> MetricAvailability<BiomechanicsResult> {
        let data = RunData(session)
        let version = MethodVersion.biomechanicsSingleSource
        let failure = MetricAvailability<BiomechanicsResult>.unavailable(reason: "No defensible single step source.",
            guidance: "Check active duration and Watch step intervals.", methodVersion: version)
        guard let workout = session.healthKitWorkout, data.seconds > 0,
              data.seconds.isFinite else { return failure }
        let steps = singleSourceSteps(for: workout, activeWindows: data.windows, pauses: data.pauses)
        guard let source = steps.first?.source else { return failure }
        let count = steps.reduce(0) { $0 + $1.value }
        guard count.isFinite else { return failure }
        let intervals = steps.map { TimeIntervalWindow(start: $0.start, end: $0.end) }
        let uncovered = SourceDeduplicator.subtractWindows(from: data.windows, removing: intervals)
        let covered = data.seconds - uncovered.reduce(0) { $0 + $1.duration }
        guard covered > 0, covered.isFinite else { return failure }
        let boundariesAligned = steps.allSatisfy { sample in
            data.windows.contains { sample.start >= $0.start.addingTimeInterval(-15) && sample.end <= $0.end.addingTimeInterval(15) }
        }
        let aligned = covered >= 0.95 * data.seconds && boundariesAligned
        let distance = data.treadmillDistance
        return .available(value: .init(cadenceStepsPerMinute: count / covered * 60,
            averageStepLengthMeters: aligned ? distance.map { $0 / count } : nil, totalSteps: count,
            stepSourceName: source.sourceName), provenance: .derived,
            quality: session.isDemo ? .syntheticDemo : aligned ? .good : .partial, methodVersion: version,
            note: aligned ? nil : "Step coverage is incomplete or crosses a boundary. Cadence reflects covered windows and step length is withheld.")
    }

    public static func singleSourceSteps(for workout: HealthKitWorkoutRecord, activeWindows: [TimeIntervalWindow],
                                         pauses: [TimeIntervalWindow]) -> [QuantityIntervalSample] {
        let samples = workout.stepCountSamples.filter { sample in
            sample.source != nil && sample.value > 0 && sample.value.isFinite &&
            activeWindows.contains { $0.intersects(.init(start: sample.start, end: sample.end)) }
        }
        let sources = Dictionary(grouping: samples) { $0.source! }
        guard let best = sources.keys.map({ stepSourceRank($0, workoutSource: workout.source) }).max() else { return [] }
        let selected = sources.keys.filter { stepSourceRank($0, workoutSource: workout.source) == best }
        guard selected.count == 1, let source = selected.first, let steps = sources[source] else { return [] }
        return nonOverlappingSteps(steps, pauses: pauses)
    }

    static func stepSourceRank(_ source: SampleSourceMetadata, workoutSource: SampleSourceMetadata) -> Int {
        (source.isWatch ? 4 : 0) + (source == workoutSource ? 2 : source.bundleIdentifier == workoutSource.bundleIdentifier ? 1 : 0)
    }

    static func nonOverlappingSteps(_ samples: [QuantityIntervalSample], pauses: [TimeIntervalWindow]) -> [QuantityIntervalSample] {
        let sorted = samples.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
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
