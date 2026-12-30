import Foundation

public enum BiomechanicsAnalyzer: Sendable {
    public static func analyze(session: MatchedRunSession) -> MetricAvailability<BiomechanicsResult> {
        let data = RunData(session)
        let version = MethodVersion.biomechanicsSingleSource
        let failure = MetricAvailability<BiomechanicsResult>.unavailable(reason: "No defensible single step source.",
            guidance: "Check active duration and Watch step intervals.", methodVersion: version)
        guard let workout = session.healthKitWorkout, session.activeDurationSeconds > 0,
              session.activeDurationSeconds.isFinite else { return failure }
        let samples = workout.stepCountSamples.filter { sample in
            sample.source != nil && sample.value > 0 && sample.value.isFinite &&
            data.windows.contains { $0.intersects(.init(start: sample.start, end: sample.end)) }
        }
        let sources = Dictionary(grouping: samples) { $0.source! }
        func rank(_ source: SampleSourceMetadata) -> Int {
            (source.isWatch ? 4 : 0) + (source == workout.source ? 2 : source.bundleIdentifier == workout.source.bundleIdentifier ? 1 : 0)
        }
        guard let best = sources.keys.map(rank).max() else { return failure }
        let selected = sources.keys.filter { rank($0) == best }
        guard selected.count == 1, let source = selected.first, let steps = sources[source] else { return failure }
        let count = steps.reduce(0) { $0 + $1.value }
        guard count.isFinite else { return failure }
        let intervals = steps.map { TimeIntervalWindow(start: $0.start, end: $0.end) }
        let uncovered = SourceDeduplicator.subtractWindows(from: data.windows, removing: intervals)
        let covered = data.seconds - uncovered.reduce(0) { $0 + $1.duration }
        let aligned = covered >= 0.7 * session.activeDurationSeconds && steps.allSatisfy { sample in
            data.windows.contains { sample.start >= $0.start.addingTimeInterval(-15) && sample.end <= $0.end.addingTimeInterval(15) }
        }
        let distance = data.treadmillDistance
        return .available(value: .init(cadenceStepsPerMinute: count / session.activeDurationSeconds * 60,
            averageStepLengthMeters: aligned ? distance.map { $0 / count } : nil, totalSteps: count,
            stepSourceName: source.sourceName), provenance: .derived,
            quality: session.isDemo ? .syntheticDemo : aligned ? .good : .partial, methodVersion: version,
            note: aligned ? nil : "Step coverage is incomplete or crosses a boundary. Cadence is approximate and step length is withheld.")
    }
}
