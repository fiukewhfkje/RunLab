import Foundation

public enum RunScope: String, CaseIterable, Sendable {
    case all = "All"
    case indoor = "Indoor"
    case outdoor = "Outdoor"

    public func includes(_ session: MatchedRunSession) -> Bool {
        switch self {
        case .all: session.isRun
        case .indoor: session.isIndoorRun
        case .outdoor: session.isRun && session.healthKitWorkout?.indoorClassification == .confirmedOutdoor
        }
    }
}

public enum RecordsAndStatsEngine: Sendable {
    private static let maxPlausibleSpeedMetersPerSecond: Double = 12.0

    public static func climbMeters(for run: MatchedRunSession) -> Double? {
        guard run.isRun else { return nil }
        if run.treadmillSession != nil,
           let gain = FlatEquivalentPaceEngine.evaluate(session: run).value?.equivalentElevationGainMeters {
            return (gain.isFinite && gain > 0) ? gain : nil
        }
        guard let gain = run.healthKitWorkout?.elevationAscendedMeters, gain.isFinite, gain > 0 else { return nil }
        return gain
    }

    private static func fillElapsedGaps(_ spans: [RunSpan]) -> [RunSpan] {
        var result: [RunSpan] = []
        result.reserveCapacity(spans.count)
        for span in spans where span.end > span.start {
            if let last = result.last, span.start > last.end {
                result.append(RunSpan(start: last.end, end: span.start, speed: 0, grade: nil))
            }
            result.append(span)
        }
        return result
    }

    private static func elapsedRecordGroups(_ data: RunData) -> [[RunSpan]] {
        if data.session.isIndoorRun && !data.spans.isEmpty {
            let filled = fillElapsedGaps(data.spans)
            return filled.isEmpty ? [] : [filled]
        }
        guard let watch = data.session.healthKitWorkout, !data.windows.isEmpty else { return [] }
        let useSpeed = watch.watchDistanceSamples.isEmpty
        let rawSamples = useSpeed ? watch.watchRunningSpeedSamples : watch.watchDistanceSamples
        let samples = SourceDeduplicator.selectSingleSourceSamples(
            rawSamples, preferredSource: watch.source, workoutWindow: watch.window
        ).selectedSamples

        var activeSpans: [RunSpan] = []
        var consumedThrough: Date?

        for sample in samples {
            let fullDuration = sample.duration
            guard fullDuration > 0, sample.value.isFinite else { continue }
            let speed = useSpeed ? sample.value : sample.value / fullDuration
            if useSpeed {
                guard speed > 0, speed <= maxPlausibleSpeedMetersPerSecond else { continue }
            } else {
                guard sample.value >= 0, speed <= maxPlausibleSpeedMetersPerSecond else { continue }
            }
            let start = max(sample.start, consumedThrough ?? sample.start)
            guard sample.end > start else { continue }
            let sampleWindow = TimeIntervalWindow(start: start, end: sample.end)
            consumedThrough = sample.end

            for active in data.windows where active.intersects(sampleWindow) {
                let s = max(sampleWindow.start, active.start)
                let e = min(sampleWindow.end, active.end)
                guard e > s else { continue }
                activeSpans.append(RunSpan(start: s, end: e, speed: speed, grade: nil))
            }
        }
        let filled = fillElapsedGaps(activeSpans)
        return filled.isEmpty ? [] : [filled]
    }

    private static func bestWindow(_ group: [RunSpan], target: Double, byTime: Bool, flat: Bool) -> Double? {
        var best: Double?
        for steps in [group, Array(group.reversed())] {
            var left = 0, size = 0.0, value = 0.0
            func width(_ step: RunSpan) -> Double { byTime ? step.seconds : step.meters }
            func contribution(_ step: RunSpan) -> Double {
                if byTime { return step.meters }
                if flat, let grade = step.grade { return step.seconds / FlatEquivalentPaceEngine.costRatio(inclinePercent: grade) }
                return step.seconds
            }
            for i in steps.indices {
                let step = steps[i]
                if flat && step.grade == nil {
                    left = i + 1
                    size = 0
                    value = 0
                    continue
                }
                size += width(step)
                value += contribution(step)
                guard size >= target else { continue }
                while left < i && size - width(steps[left]) >= target {
                    size -= width(steps[left])
                    value -= contribution(steps[left])
                    left += 1
                }
                let leftWidth = width(steps[left])
                let result: Double
                if leftWidth > 0 {
                    let fraction = (size - target) / leftWidth
                    result = value - contribution(steps[left]) * fraction
                } else {
                    result = value
                }
                if byTime { best = max(best ?? 0, result / target) }
                else { best = min(best ?? .infinity, result) }
            }
        }
        return best
    }

    public static func personalRecords(sessions: [MatchedRunSession], units: UnitPreference = .imperial) -> [PersonalRecord] {
        var records: [PersonalRecordCategory: PersonalRecord] = [:]
        for session in sessions where session.isRun && !session.isManualOnly {
            let data = RunData(session)
            let elapsedGroups = elapsedRecordGroups(data)
            let continuousGroups = data.session.isIndoorRun && !data.spans.isEmpty ? data.groups() : []
            for category in PersonalRecordCategory.allCases {
                let value: Double?
                let unit: String
                var source: MeasurementProvenance = .derived
                switch category {
                case .longestDistance:
                    value = session.primaryDistanceMeters?.value ?? data.distance
                    source = session.primaryDistanceMeters?.provenance ?? .derived
                    unit = "m"
                case .greatestElevationGain:
                    value = climbMeters(for: session)
                    unit = "m"
                case .highestSpeed10Min:
                    value = elapsedGroups.compactMap { bestWindow($0, target: 600, byTime: true, flat: false) }.max()
                    unit = "m/s"
                default:
                    let target = category == .fastestMile ? 1609.344 : category == .fastest10K ? 10000.0 : 5000.0
                    let flat = category == .fastestFlatEquivalent5K
                    if flat { source = .experimentalEstimate }
                    let candidateGroups = flat ? continuousGroups : elapsedGroups
                    if let bestSplit = candidateGroups.compactMap({ bestWindow($0, target: target, byTime: false, flat: flat) }).min() {
                        value = bestSplit
                    } else if !flat {
                        let totalDist = session.primaryDistanceMeters?.value ?? data.distance
                        let elapsedSec = max(
                            session.activeDurationSeconds,
                            session.healthKitWorkout?.window.duration ?? session.endDate.timeIntervalSince(session.startDate)
                        )
                        if let totalDist, totalDist.isFinite, totalDist >= target,
                           elapsedSec > 0, elapsedSec.isFinite,
                           (totalDist / elapsedSec) <= maxPlausibleSpeedMetersPerSecond {
                            value = elapsedSec * (target / totalDist)
                        } else {
                            value = nil
                        }
                    } else {
                        value = nil
                    }
                    unit = "s"
                }
                guard let value, value > 0, value.isFinite else { continue }
                if let old = records[category], unit == "s" ? value >= old.value : value <= old.value { continue }
                let formatted: String
                switch category {
                case .longestDistance: formatted = RunLabFormatting.formatDistance(meters: value, units: units)
                case .greatestElevationGain: formatted = RunLabFormatting.formatElevation(meters: value, units: units)
                case .highestSpeed10Min: formatted = RunLabFormatting.formatSpeed(metersPerSecond: value, units: units)
                default: formatted = RunLabFormatting.formatDuration(seconds: value)
                }
                records[category] = .init(category: category, value: value, unitLabel: unit, formattedPrimary: formatted,
                    sessionID: session.id, date: session.startDate, provenance: source)
            }
        }
        return PersonalRecordCategory.allCases.compactMap { records[$0] }
    }

    public static func evaluate(sessions: [MatchedRunSession], units: UnitPreference = .imperial,
                                referenceDate: Date = Date()) -> MetricAvailability<RunningStatsSummary> {
        let stats = summarize(sessions: sessions, units: units, referenceDate: referenceDate)
        guard stats.totalRuns > 0 else {
            return .unavailable(reason: "No recorded runs in this period.", guidance: "Check the date and session history.",
                                methodVersion: "running_stats_v1")
        }
        return .available(value: stats, provenance: .derived, quality: sessions.contains(where: \.isDemo) ? .syntheticDemo : .good,
                          methodVersion: "running_stats_v1")
    }

    public static func summarize(sessions: [MatchedRunSession], units: UnitPreference = .imperial,
                                 referenceDate: Date = Date(), calendar: Calendar = Calendar(identifier: .iso8601)) -> RunningStatsSummary {
        var calendar = calendar
        calendar.firstWeekday = 2
        var weeks: [Date: WeeklyVolumeBucket] = [:]
        var result = RunningStatsSummary()
        var seen = Set<UUID>()
        let runs = sessions.filter { $0.isRun && $0.startDate <= referenceDate && seen.insert($0.id).inserted }
        for run in runs {
            guard let monday = calendar.dateInterval(of: .weekOfYear, for: run.startDate)?.start else { continue }
            let distance = run.primaryDistanceMeters?.value ?? RunData(run).distance ?? 0
            let gain = climbMeters(for: run) ?? 0
            guard distance.isFinite, run.activeDurationSeconds.isFinite else { continue }
            result.totalRuns += 1
            if run.isMatched { result.matchedRuns += 1 }
            result.totalDistanceMeters += distance
            result.totalEquivalentElevationGainMeters += gain
            result.totalActiveDurationSeconds += run.activeDurationSeconds
            let age = referenceDate.timeIntervalSince(run.startDate)
            if age < 7 * 86400 { result.last7DaysDistanceMeters += distance }
            if age < 30 * 86400 { result.last30DaysDistanceMeters += distance }
            var bucket = weeks[monday] ?? .init(weekStart: monday, distanceMeters: 0, elevationGainMeters: 0, runCount: 0)
            bucket.distanceMeters += distance
            bucket.elevationGainMeters += gain
            bucket.runCount += 1
            weeks[monday] = bucket
        }
        result.weeklyBuckets = weeks.values.sorted { $0.weekStart < $1.weekStart }
        result.personalRecords = personalRecords(sessions: runs, units: units)
        return result
    }
}
