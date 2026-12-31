import Foundation

public enum DeviceAgreementAnalyzer: Sendable {
    private static let version = MethodVersion.deviceAgreementBlandAltman

    public static func analyze(session: MatchedRunSession) -> MetricAvailability<DeviceAgreementPoint> {
        let data = RunData(session)
        let failure = MetricAvailability<DeviceAgreementPoint>.unavailable(reason: "Missing comparable Watch and treadmill distances.",
            guidance: "Use matching whole-run boundaries or recorded distances for the same moving intervals.", methodVersion: version)
        guard session.isIndoorRun, let watch = session.healthKitWorkout, let belt = session.treadmillSession, data.seconds > 0 else { return failure }
        var watchMeters = data.whole ? watch.watchTotalDistanceMeters : nil
        if watchMeters == nil {
            let samples = watch.watchDistanceSamples.filter { sample in
                sample.value >= 0 && sample.value.isFinite && (sample.source == nil || sample.source == watch.source) &&
                data.windows.contains { sample.start >= $0.start && sample.end <= $0.end }
            }.sorted { $0.start < $1.start }
            guard !samples.isEmpty, zip(samples, samples.dropFirst()).allSatisfy({ $0.end <= $1.start }),
                  abs(samples.reduce(0) { $0 + $1.duration } - data.seconds) < 1 else { return failure }
            watchMeters = samples.reduce(0) { $0 + $1.value }
        }
        var distance = data.whole ? belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters : nil
        var source = belt.manualEntry == nil ? belt.totalDistanceProvenance : .manualInput
        if distance == nil {
            guard abs(data.spans.reduce(0) { $0 + $1.seconds } - data.seconds) < 1 else { return failure }
            distance = data.spans.reduce(0) { $0 + $1.meters }
            source = .derived
        }
        guard let a = watchMeters, a >= 0, a.isFinite, let b = distance, b > 0, b.isFinite else { return failure }
        let signed = 100 * (a - b) / b
        guard signed.isFinite else { return failure }
        return .available(value: .init(sessionID: session.id, date: session.startDate, meanSpeedMetersPerSecond: b / data.seconds,
            watchDistanceMeters: a, treadmillDistanceMeters: b, treadmillProvenance: source,
            signedDisagreementPercent: signed, absoluteDisagreementPercent: abs(signed)),
            provenance: .derived, quality: session.isDemo ? .syntheticDemo : .good, methodVersion: version)
    }

    public static func summarize(sessions: [MatchedRunSession]) -> MetricAvailability<DeviceAgreementSummary> {
        var ids = Set<UUID>()
        let points = sessions.compactMap { analyze(session: $0).value }.filter { ids.insert($0.id).inserted }.sorted { $0.date < $1.date }
        guard points.count >= 2 else {
            return .unavailable(reason: "Sample spread needs two matched runs.", guidance: "Include distinct matched workouts.", methodVersion: version)
        }
        let mean = points.map(\.signedDisagreementPercent).runMean!
        let sd = sqrt(points.reduce(0) { $0 + pow($1.signedDisagreementPercent - mean, 2) } / Double(points.count - 1))
        let groups = Dictionary(grouping: points) { point in
            let mph = RunLabFormatting.speedValue(metersPerSecond: point.meanSpeedMetersPerSecond, units: .imperial)
            return mph < 6 ? "Easy" : mph <= 7.5 ? "Moderate" : "Fast"
        }
        let bands = ["Easy", "Moderate", "Fast"].compactMap { label -> SpeedBandAgreement? in
            guard let group = groups[label] else { return nil }
            return .init(id: label.lowercased(), label: label, sampleCount: group.count,
                meanSignedPercent: group.map(\.signedDisagreementPercent).runMean!,
                meanAbsolutePercent: group.map(\.absoluteDisagreementPercent).runMean!)
        }
        return .available(value: .init(points: points, meanSignedPercent: mean,
            meanAbsolutePercent: points.map(\.absoluteDisagreementPercent).runMean!, standardDeviationPercent: sd,
            lowerLimitOfAgreementPercent: mean - 1.96 * sd, upperLimitOfAgreementPercent: mean + 1.96 * sd, speedBands: bands),
            provenance: .derived, quality: sessions.contains(where: \.isDemo) ? .syntheticDemo : .good, methodVersion: version)
    }
}
