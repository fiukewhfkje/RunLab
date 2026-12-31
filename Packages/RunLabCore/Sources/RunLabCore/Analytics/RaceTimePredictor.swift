import Foundation

public enum RaceTimePredictor: Sendable {
    private struct Anchor {
        let id: UUID
        let date: Date
        let meters: Double
        let time: Double
        let effort: Double
        let flat: Bool
        let demo: Bool

        func prediction(_ distance: RaceDistance) -> Double {
            let reserve = min(0.10, max(0, 0.94 - effort) * 0.35)
            return time / (1 + reserve) * pow(distance.meters / meters, distance == .halfMarathon ? 1.08 : 1.06)
        }
    }

    private struct Effort {
        var meters = 0.0, seconds = 0.0, flat = 0.0, known = 0.0, beats = 0.0, covered = 0.0

        mutating func include(_ step: RunSpan, rate: Double?, sign: Double = 1) {
            let dt = sign * step.seconds
            seconds += dt
            meters += dt * step.speed
            if let grade = step.grade {
                known += dt
                flat += dt / FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)
            }
            if let rate {
                beats += rate * dt
                covered += dt
            }
        }

        func anchor(_ session: MatchedRunSession, start: Date, maxHR: Double) -> Anchor? {
            guard seconds >= 720, meters >= 2000, meters.isFinite, covered >= 0.7 * seconds else { return nil }
            let effort = beats / covered / maxHR
            guard (0.65...1).contains(effort) else { return nil }
            let useFlat = abs(known - seconds) < 0.001
            return Anchor(id: session.id, date: start, meters: meters, time: useFlat ? flat : seconds,
                          effort: effort, flat: useFlat, demo: session.isDemo)
        }
    }

    public static func predict(sessions: [MatchedRunSession], profile: UserPhysiologyProfile,
                               referenceDate: Date = Date()) -> MetricAvailability<RacePredictionSet> {
        let version = MethodVersion.racePredictionRiegelEffort
        guard let target = profile.resolvedMaxHeartRate() else {
            return .unavailable(reason: "Missing maximum heart rate.", guidance: "Check profile age or HRmax.", methodVersion: version)
        }
        var best: Anchor?
        for session in sessions where session.isIndoorRun && (0...56 * 86400.0).contains(referenceDate.timeIntervalSince(session.startDate)) {
            let data = RunData(session)
            for group in data.groups() {
                var left = 0, first = 0
                var rolling = Effort(), sustained = Effort()
                var lastHR: HeartRateSample?
                var rates: [Double?] = []
                func consider(_ effort: Effort, from index: Int) {
                    guard let candidate = effort.anchor(session, start: group[index].start, maxHR: target.bpm) else { return }
                    if candidate.prediction(.fiveK) < (best?.prediction(.fiveK) ?? .infinity) { best = candidate }
                }
                for (i, step) in group.enumerated() {
                    if let reading = data.readings(step.start, step.end).last { lastHR = reading }
                    rates.append(lastHR.flatMap { step.end.timeIntervalSince($0.timestamp) <= 5 ? $0.bpm : nil })
                    guard step.speed > 0.5 else {
                        rolling = Effort()
                        sustained = Effort()
                        first = i + 1
                        left = first
                        continue
                    }
                    sustained.include(step, rate: rates[i])
                    rolling.include(step, rate: rates[i])
                    while rolling.seconds - group[left].seconds >= 720 && rolling.meters - group[left].meters >= 2000 {
                        rolling.include(group[left], rate: rates[left], sign: -1)
                        left += 1
                    }
                    consider(rolling, from: left)
                    if first != left { consider(sustained, from: first) }
                }
            }
        }
        guard let anchor = best else {
            return .unavailable(reason: "No qualifying sustained effort in the last 56 days.",
                guidance: "Requires 12 continuous recorded minutes, 2 km and sufficient heart rate data at ≥65% HRmax.", methodVersion: version)
        }
        let predictions = RaceDistance.allCases.map { distance in
            let time = anchor.prediction(distance)
            let width = min(0.45, 0.06 + 0.05 * abs(log(distance.meters / anchor.meters)) + 0.25 * max(0, 0.94 - anchor.effort))
            return RacePrediction(distance: distance, predictedSeconds: time, optimisticSeconds: time * (1 - width),
                conservativeSeconds: time * (1 + width), predictedPaceMetersPerSecond: distance.meters / time)
        }
        let description = String(format: "%.2f km at %.0f%% of assumed maximum heart rate, using %@ time.",
            anchor.meters / 1000, anchor.effort * 100, anchor.flat ? "flat-equivalent" : "recorded")
        return .available(value: .init(predictions: predictions, anchorSessionID: anchor.id, anchorDate: anchor.date,
            anchorDistanceMeters: anchor.meters, anchorDurationSeconds: anchor.time, anchorEffortFraction: anchor.effort,
            anchorDescription: description, usesFlatEquivalentAnchor: anchor.flat), provenance: .experimentalEstimate,
            quality: anchor.demo ? .syntheticDemo : target.isTeen ? .exploratoryTeen : .good, methodVersion: version,
            note: "Heuristic range from sustained pace. Speed adjustment capped at 10%.")
    }
}
