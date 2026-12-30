import Foundation

public enum CardiacDriftAnalyzer: Sendable {
    public static func analyze(session: MatchedRunSession, minDurationSeconds: TimeInterval = 1200,
                               binWidthSeconds: TimeInterval = 30) -> MetricAvailability<CardiacDriftResult> {
        let data = RunData(session)
        let confirmed = session.treadmillSession?.manualEntry?.isConfirmedConstantWorkload == true
        let sections = confirmed && session.treadmillSession?.samples.isEmpty == true ? data.windows :
            data.groups(steady: true, confirmed: confirmed).map { TimeIntervalWindow(start: $0[0].start, end: $0.last!.end) }
        let version = MethodVersion.cardiacDriftHalfMedian
        guard let section = sections.max(by: { $0.duration < $1.duration }), binWidthSeconds > 0,
              binWidthSeconds.isFinite, section.duration >= minDurationSeconds else {
            return .unavailable(reason: "No sufficiently long uninterrupted constant workload.",
                                guidance: "Check speed, grade and pauses.", methodVersion: version)
        }
        let warmup = section.duration >= minDurationSeconds + 180 ? 180.0 : 0
        let start = section.start.addingTimeInterval(warmup)
        let half = section.end.timeIntervalSince(start) / 2
        var missing = false
        func summarize(_ from: Date) -> (mean: Double, coverage: Double)? {
            guard half > 0, half / binWidthSeconds <= 100000 else { return nil }
            let count = Int(ceil(half / binWidthSeconds))
            var medians: [Double] = []
            for i in 0..<count {
                let left = from.addingTimeInterval(Double(i) * binWidthSeconds)
                let right = from.addingTimeInterval(min(half, Double(i + 1) * binWidthSeconds))
                let values = data.readings(left, right).map(\.bpm).sorted()
                if values.isEmpty {
                    if missing { return nil }
                    missing = true
                } else {
                    missing = false
                    medians.append((values[(values.count - 1) / 2] + values[values.count / 2]) / 2)
                }
            }
            let coverage = Double(medians.count) / Double(count)
            guard coverage >= 0.9, let mean = medians.runMean else { return nil }
            return (mean, coverage)
        }
        guard half * 2 >= minDurationSeconds, let early = summarize(start), let late = summarize(start.addingTimeInterval(half)) else {
            return .unavailable(reason: "Insufficient steady heart rate coverage.",
                guidance: "Each half needs 90% populated bins and no adjacent empty bins.", methodVersion: version)
        }
        return .available(value: .init(driftPercent: 100 * (late.mean / early.mean - 1),
            earlyHalfMeanHRBPM: early.mean, lateHalfMeanHRBPM: late.mean, steadyDurationSeconds: half * 2,
            binWidthSeconds: binWidthSeconds, earlyHalfBinCoverage: early.coverage, lateHalfBinCoverage: late.coverage),
            provenance: .derived, quality: session.isDemo ? .syntheticDemo : .good, methodVersion: version)
    }
}
