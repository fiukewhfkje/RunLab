import Foundation

public enum EfficiencyAnalyzer: Sendable {
    public static func analyze(session: MatchedRunSession) -> MetricAvailability<EfficiencyResult> {
        let data = RunData(session)
        let duration = session.activeDurationSeconds
        guard let distance = data.distance, duration >= 300, duration.isFinite,
              data.coverage >= 0.7, let heart = data.hearts.map(\.bpm).runMean, heart.isFinite else {
            return .unavailable(reason: "Insufficient matched distance, duration or heart rate coverage.",
                guidance: "Requires five active minutes with at least 70% heart rate coverage.",
                methodVersion: MethodVersion.efficiencyMetersPerBeat)
        }
        let speed = distance / duration * 60
        return .available(value: .init(metersPerBeat: speed / heart, meanSpeedMetersPerMinute: speed,
            meanHeartRateBPM: heart, averageInclinePercent: data.grade), provenance: .derived,
            quality: session.isDemo ? .syntheticDemo : .good, methodVersion: MethodVersion.efficiencyMetersPerBeat)
    }
}
