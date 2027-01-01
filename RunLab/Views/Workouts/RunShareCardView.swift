import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

private enum RunShareCardPalette {
    static let backgroundTop = Color(red: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x11 / 255.0)
    static let backgroundBottom = Color(red: 0x14 / 255.0, green: 0x18 / 255.0, blue: 0x21 / 255.0)
    static let surfaceTile = Color(red: 0x1B / 255.0, green: 0x21 / 255.0, blue: 0x2E / 255.0)
    static let surfaceStrip = Color(red: 0x18 / 255.0, green: 0x1D / 255.0, blue: 0x28 / 255.0)
    static let hairline = Color.white.opacity(0.10)
    static let guideLine = Color.white.opacity(0.08)

    static let tint = Color(red: 0xC8 / 255.0, green: 0xFF / 255.0, blue: 0x2E / 255.0)
    static let heartRate = Color(red: 0xFF / 255.0, green: 0x4D / 255.0, blue: 0x6D / 255.0)
    static let speed = Color(red: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0)
    static let incline = Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0)
    static let vo2 = Color(red: 0xA7 / 255.0, green: 0x8B / 255.0, blue: 0xFA / 255.0)
    static let positiveDelta = Color(red: 0x34 / 255.0, green: 0xD3 / 255.0, blue: 0x99 / 255.0)
    static let warning = Color(red: 0xFB / 255.0, green: 0xBF / 255.0, blue: 0x24 / 255.0)

    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color(red: 0xAB / 255.0, green: 0xB8 / 255.0, blue: 0xC9 / 255.0)
    static let textTertiary = Color(red: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0)

    static func provenanceColor(_ provenance: MeasurementProvenance) -> Color {
        switch provenance {
        case .watchMeasured:
            Color(red: 0x93 / 255.0, green: 0xC5 / 255.0, blue: 0xFD / 255.0)
        case .treadmillMeasured:
            Color(red: 0x6E / 255.0, green: 0xE7 / 255.0, blue: 0xB7 / 255.0)
        case .manualInput:
            Color(red: 0xFC / 255.0, green: 0xD3 / 255.0, blue: 0x4D / 255.0)
        case .derived:
            Color(red: 0xCB / 255.0, green: 0xD5 / 255.0, blue: 0xE1 / 255.0)
        case .experimentalEstimate:
            vo2
        }
    }
}

private struct MiniTraceGeometry {
    struct Point {
        let elapsed: Double
        let low: Double
        let high: Double
        var value: Double { (low + high) / 2.0 }

        init(elapsed: Double, value: Double) {
            self.elapsed = elapsed
            self.low = value
            self.high = value
        }

        init(elapsed: Double, low: Double, high: Double) {
            self.elapsed = elapsed
            self.low = low
            self.high = high
        }
    }

    static let maxTargetBins = 80

    let maxElapsed: Double
    let heartSegments: [[Point]]
    let speedSegments: [[Point]]
    let heartRange: ClosedRange<Double>?
    let speedRange: ClosedRange<Double>?
    let heartEffectiveBins: Int
    let speedEffectiveBins: Int
    let gapBands: [ClosedRange<Double>]
    let intervalBands: [ClosedRange<Double>]

    var hasAnyTrace: Bool {
        heartRange != nil || speedRange != nil
    }

    init(
        session: MatchedRunSession,
        trace: [SynchronizedTracePoint],
        intervals: [DetectedInterval],
        units: UnitPreference
    ) {
        let fallbackDuration = session.activeDurationSeconds
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let traceEnd: Double? = if let last = trace.last?.elapsedSeconds, last.isFinite { last } else { nil }
        let maxSecond = max(1.0, traceEnd ?? max(fallbackDuration.isFinite ? fallbackDuration : 0, session.endDate.timeIntervalSince(origin)))
        self.maxElapsed = maxSecond
        self.intervalBands = session.isIndoorRun ? intervals.compactMap { interval in
            let lower = max(0, min(maxSecond, interval.startOffsetSeconds))
            let upper = max(0, min(maxSecond, interval.endOffsetSeconds))
            return upper > lower ? lower...upper : nil
        } : []

        let pauseRanges = WorkoutTelemetryFormatting.mergedPauseIntervals(for: session).compactMap { win -> ClosedRange<Double>? in
            let s = max(0, win.start.timeIntervalSince(origin))
            let e = min(maxSecond, win.end.timeIntervalSince(origin))
            return e - s >= 3 ? s...e : nil
        }
        self.gapBands = pauseRanges.sorted { $0.lowerBound < $1.lowerBound }

        let preferWatchHeart = session.treadmillSession == nil
            && !(session.healthKitWorkout?.heartRateSamples.isEmpty ?? true)
        let hrResult = preferWatchHeart
            ? (segments: [[Point]](), range: Optional<ClosedRange<Double>>.none, effectiveBins: Self.maxTargetBins)
            : Self.buildSegments(trace: trace, maxElapsed: maxSecond, pauseRanges: pauseRanges) { $0.heartRateBPM }
        if hrResult.range != nil {
            self.heartSegments = hrResult.segments
            self.heartRange = hrResult.range
            self.heartEffectiveBins = hrResult.effectiveBins
        } else if let watch = session.healthKitWorkout, !watch.heartRateSamples.isEmpty {
            let hrValues = watch.heartRateSamples.compactMap { sample -> Point? in
                guard sample.bpm.isFinite, sample.bpm > 0 else { return nil }
                let sec = sample.timestamp.timeIntervalSince(origin)
                guard sec >= 0, sec <= maxSecond else { return nil }
                let insidePause = pauseRanges.contains { $0.contains(sec) }
                guard !insidePause else { return nil }
                return Point(elapsed: sec, value: sample.bpm)
            }.sorted { $0.elapsed < $1.elapsed }
            var spacings: [Double] = []
            if hrValues.count >= 2 {
                for i in 1..<hrValues.count {
                    let prev = hrValues[i - 1].elapsed
                    let curr = hrValues[i].elapsed
                    let crossesPause = pauseRanges.contains { $0.lowerBound < curr && $0.upperBound > prev }
                    let dt = curr - prev
                    if !crossesPause && dt > 0 && dt.isFinite { spacings.append(dt) }
                }
                spacings.sort()
            }
            let medianSpacing = spacings.isEmpty ? 15.0 : spacings[spacings.count / 2]
            let hrGap = min(90.0, max(40.0, medianSpacing * 3.0))
            let fallbackHR = Self.buildTimedSegments(points: hrValues, pauseRanges: pauseRanges, gapThreshold: hrGap, maxElapsed: maxSecond)
            self.heartSegments = fallbackHR.segments
            self.heartRange = fallbackHR.range
            self.heartEffectiveBins = fallbackHR.effectiveBins
        } else {
            self.heartSegments = hrResult.segments
            self.heartRange = hrResult.range
            self.heartEffectiveBins = hrResult.effectiveBins
        }

        let spdResult = Self.buildSegments(trace: trace, maxElapsed: maxSecond, pauseRanges: pauseRanges) { point in
            point.speedMetersPerSecond.map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
        }
        if spdResult.range != nil {
            self.speedSegments = spdResult.segments
            self.speedRange = spdResult.range
            self.speedEffectiveBins = spdResult.effectiveBins
        } else {
            let watchSpeed = WorkoutTelemetryFormatting.watchSpeedSamples(for: session, origin: origin, end: maxSecond, bucketed: false)
            let pts = watchSpeed.points.map {
                Point(elapsed: $0.second, value: RunLabFormatting.speedValue(metersPerSecond: $0.speedMPS, units: units))
            }
            let fallbackSpd = Self.buildTimedSegments(
                points: pts,
                pauseRanges: pauseRanges,
                gapThreshold: watchSpeed.gapThreshold,
                maxElapsed: maxSecond
            )
            self.speedSegments = fallbackSpd.segments
            self.speedRange = fallbackSpd.range
            self.speedEffectiveBins = fallbackSpd.effectiveBins
        }
    }

    private static func buildTimedSegments(
        points: [Point],
        pauseRanges: [ClosedRange<Double>],
        gapThreshold: Double,
        maxElapsed: Double
    ) -> (segments: [[Point]], range: ClosedRange<Double>?, effectiveBins: Int) {
        guard !points.isEmpty else { return ([], nil, maxTargetBins) }
        var segments: [[Point]] = []
        var current: [Point] = []
        for point in points {
            if let prev = current.last {
                let crossesPause = pauseRanges.contains { $0.lowerBound < point.elapsed && $0.upperBound > prev.elapsed }
                if crossesPause || point.elapsed - prev.elapsed >= gapThreshold {
                    segments.append(current)
                    current = []
                }
            }
            current.append(point)
        }
        if !current.isEmpty { segments.append(current) }
        return Self.binSegments(segments, maxElapsed: maxElapsed, pauseRanges: pauseRanges)
    }

    private static func binSegments(
        _ rawSegments: [[Point]],
        maxElapsed: Double,
        pauseRanges: [ClosedRange<Double>]
    ) -> (segments: [[Point]], range: ClosedRange<Double>?, effectiveBins: Int) {
        guard rawSegments.contains(where: { !$0.isEmpty }) else {
            return ([], nil, maxTargetBins)
        }
        var spacings: [Double] = []
        for segment in rawSegments where segment.count >= 2 {
            for i in 1..<segment.count {
                let prev = segment[i - 1].elapsed
                let curr = segment[i].elapsed
                let dt = curr - prev
                let crossesPause = pauseRanges.contains { $0.lowerBound < curr && $0.upperBound > prev }
                if !crossesPause && dt > 0 && dt.isFinite {
                    spacings.append(dt)
                }
            }
        }
        spacings.sort()
        let medianSpacing = spacings.isEmpty ? 1.0 : spacings[spacings.count / 2]
        let minBinWidth = max(1.0, medianSpacing * 1.15)
        let effectiveBins = min(maxTargetBins, max(12, Int((maxElapsed / minBinWidth).rounded(.down))))
        let binWidth = max(1.0, maxElapsed / Double(effectiveBins))
        var binnedSegments: [[Point]] = []
        var trackLow = Double.infinity
        var trackHigh = -Double.infinity

        struct BinItem {
            let bin: Int
            let elapsed: Double
            var low: Double
            var high: Double
        }

        for segment in rawSegments where !segment.isEmpty {
            var bins: [BinItem] = []
            var currentBin: Int?
            var bucket: [Point] = []

            func flush(_ bin: Int) {
                guard !bucket.isEmpty else { return }
                let meanElapsed = bucket.reduce(0.0) { $0 + $1.elapsed } / Double(bucket.count)
                let gridCenter = min(maxElapsed, max(0, (Double(bin) + 0.5) * binWidth))
                let sec = pauseRanges.contains { $0.contains(gridCenter) } ? meanElapsed : gridCenter
                let sortedVals = bucket.map(\.value).sorted()
                let trim = sortedVals.count >= 6 ? 1 : 0
                bins.append(BinItem(bin: bin, elapsed: sec, low: sortedVals[trim], high: sortedVals[sortedVals.count - 1 - trim]))
            }

            for point in segment {
                let bin = min(effectiveBins - 1, max(0, Int((max(0, point.elapsed) / binWidth).rounded(.down))))
                if let active = currentBin, bin != active {
                    flush(active)
                    bucket.removeAll(keepingCapacity: true)
                }
                currentBin = bin
                bucket.append(point)
            }
            if let active = currentBin {
                flush(active)
            }

            if bins.count >= 2 {
                for i in 1..<bins.count {
                    guard bins[i].bin == bins[i - 1].bin + 1 else { continue }
                    if bins[i - 1].high < bins[i].low {
                        let mid = (bins[i - 1].high + bins[i].low) / 2.0
                        bins[i - 1].high = mid
                        bins[i].low = mid
                    } else if bins[i - 1].low > bins[i].high {
                        let mid = (bins[i - 1].low + bins[i].high) / 2.0
                        bins[i - 1].low = mid
                        bins[i].high = mid
                    }
                }
            }

            let pts = bins.map { item -> Point in
                trackLow = min(trackLow, item.low)
                trackHigh = max(trackHigh, item.high)
                return Point(elapsed: item.elapsed, low: item.low, high: item.high)
            }
            if !pts.isEmpty { binnedSegments.append(pts) }
        }
        let range = trackLow <= trackHigh ? trackLow...trackHigh : nil
        return (binnedSegments, range, effectiveBins)
    }

    private static func buildSegments(
        trace: [SynchronizedTracePoint],
        maxElapsed: Double,
        pauseRanges: [ClosedRange<Double>],
        value: (SynchronizedTracePoint) -> Double?
    ) -> (segments: [[Point]], range: ClosedRange<Double>?, effectiveBins: Int) {
        var rawSegments: [[Point]] = []
        var current: [Point] = []

        for point in trace {
            guard !point.isGap, let y = value(point), y.isFinite else {
                if !current.isEmpty {
                    rawSegments.append(current)
                    current = []
                }
                continue
            }
            current.append(Point(elapsed: point.elapsedSeconds, value: y))
        }
        if !current.isEmpty {
            rawSegments.append(current)
        }

        return Self.binSegments(rawSegments, maxElapsed: maxElapsed, pauseRanges: pauseRanges)
    }

    static func normalizedY(value: Double, range: ClosedRange<Double>, minimumSpan: Double, height: CGFloat) -> CGFloat {
        let verticalPad: CGFloat = 8
        let drawableHeight = max(1, height - verticalPad * 2)
        let rawSpan = range.upperBound - range.lowerBound
        let lower: Double
        let upper: Double
        if rawSpan >= minimumSpan {
            let pad = rawSpan * 0.12
            lower = range.lowerBound - pad
            upper = range.upperBound + pad
        } else {
            let center = (range.lowerBound + range.upperBound) / 2
            lower = center - minimumSpan / 2
            upper = center + minimumSpan / 2
        }
        let span = max(0.0001, upper - lower)
        let fraction = min(1, max(0, (value - lower) / span))
        return height - verticalPad - CGFloat(fraction) * drawableHeight
    }
}

struct RunShareCardPoster: View {
    let session: MatchedRunSession
    let analysis: WorkoutAnalysisSnapshot
    let units: UnitPreference
    let effectiveVO2Max: MetricAvailability<VO2MaxEstimate>?

    private let traceGeometry: MiniTraceGeometry

    init(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        units: UnitPreference,
        effectiveVO2Max: MetricAvailability<VO2MaxEstimate>? = nil
    ) {
        self.session = session
        self.analysis = analysis
        self.units = units
        self.effectiveVO2Max = effectiveVO2Max
        self.traceGeometry = MiniTraceGeometry(
            session: session,
            trace: analysis.synchronizedTrace,
            intervals: analysis.intervals.value?.intervals ?? [],
            units: units
        )
    }

    private var displayedVO2Max: VO2MaxEstimate? {
        if let effectiveVO2Max { return effectiveVO2Max.value }
        return analysis.vo2Max.value
    }

    private var effectiveAverageSpeed: Double? {
        guard session.activity.usesDistance else { return nil }
        if let speed = analysis.averageSpeedMetersPerSecond, speed > 0.1, speed.isFinite {
            return speed
        }
        if let distance = session.displayDistance?.value,
           distance > 0,
           session.activeDurationSeconds > 0 {
            return distance / session.activeDurationSeconds
        }
        return nil
    }

    private var formattedDate: String {
        session.startDate.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())
    }

    private var finiteAverageHR: Double? {
        guard let avg = analysis.averageHeartRateBPM, avg.isFinite, avg > 0 else { return nil }
        return avg
    }

    private var finitePeakHR: Double? {
        guard let peak = analysis.peakHeartRateBPM, peak.isFinite, peak > 0 else { return nil }
        return peak
    }

    private var hrReadout: String {
        switch (finiteAverageHR, finitePeakHR) {
        case let (avg?, peak?):
            return "\(Int(avg.rounded())) / \(Int(peak.rounded())) bpm"
        case let (avg?, nil):
            return "\(Int(avg.rounded())) bpm avg"
        case let (nil, peak?):
            return "\(Int(peak.rounded())) bpm pk"
        case (nil, nil):
            return "—"
        }
    }

    private var averageGroundContactTimeMS: Double? {
        guard session.isRun, let watch = session.healthKitWorkout else { return nil }
        let samples = watch.watchGroundContactTimeSamples
            .map(\.value)
            .filter { $0.isFinite && $0 >= 100 && $0 <= 500 }
        guard !samples.isEmpty else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }

    private var physiologyTilesData: [(label: String, value: String)] {
        var tiles: [(String, String)] = []
        if finiteAverageHR != nil || finitePeakHR != nil {
            tiles.append(("Avg / Peak HR", hrReadout))
        }
        if session.activity != .swimming,
           let climb = session.healthKitWorkout?.elevationAscendedMeters,
           climb.isFinite, climb > 0,
           !(session.isIndoorRun && analysis.flatEquivalent.isAvailable) {
            tiles.append(("Climb", "+\(RunLabFormatting.formatElevation(meters: climb, units: units))"))
        }
        if session.activity.isFootActivity {
            var stepLengthMeters = analysis.biomechanics.value?.averageStepLengthMeters
            if stepLengthMeters == nil, session.isRun, let watch = session.healthKitWorkout {
                let valid = watch.watchStrideLengthSamples.map(\.value).filter { $0.isFinite && $0 > 0.3 && $0 < 3.0 }
                if !valid.isEmpty {
                    stepLengthMeters = valid.reduce(0, +) / Double(valid.count)
                }
            }
            if let stepLength = stepLengthMeters, stepLength.isFinite, stepLength > 0 {
                let scaled = stepLength * (units == .imperial ? RunLabFormatting.feetPerMeter : 1.0)
                tiles.append(("Step Length", "\(scaled.formatted(.number.precision(.fractionLength(2)))) \(units.stepLengthUnitShort)"))
            }
            if let summary = WorkoutTelemetryFormatting.stepCountSummary(for: session, analysis: analysis) {
                if let cadence = summary.cadenceSPM {
                    tiles.append(("Cadence", "\(Int(cadence.rounded())) spm"))
                } else if summary.totalSteps.isFinite, summary.totalSteps >= 1 {
                    tiles.append(("Steps", Int(summary.totalSteps.rounded()).formatted()))
                }
            }
        }
        if session.isRun, let avgGCT = averageGroundContactTimeMS {
            tiles.append(("Ground Contact", "\(Int(avgGCT.rounded())) ms"))
        }
        if let active = session.healthKitWorkout?.activeKilocalories, active.isFinite, active > 0 {
            tiles.append(("Active Cal", "\(Int(active.rounded())) kcal"))
        }
        if let recovery = session.healthKitWorkout?.cardioRecoveryBPM, recovery.isFinite, recovery > 0 {
            tiles.append(("Recovery", "\(Int(recovery.rounded())) bpm"))
        }
        if tiles.count < 3, let incline = analysis.averageInclinePercent, session.activity != .swimming {
            tiles.append(("Avg Grade", RunLabFormatting.formatGrade(percent: incline)))
        }
        if tiles.count < 3, session.healthKitWorkout != nil, analysis.heartRateCoverageRatio > 0 {
            let pct = Int((min(1, max(0, analysis.heartRateCoverageRatio)) * 100).rounded())
            tiles.append(("HR Coverage", "\(pct)%"))
        }
        return Array(tiles.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            headerSection
            heroMetricsSection
            if session.isIndoorRun, let flatResult = analysis.flatEquivalent.value {
                flatEquivalentStrip(flatResult)
            }
            if traceGeometry.hasAnyTrace {
                miniTraceSection
            }
            physiologyStrip
        }
        .padding(22)
        .frame(width: 390, alignment: .leading)
        .background(
            LinearGradient(
                colors: [RunShareCardPalette.backgroundTop, RunShareCardPalette.backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [
                    RunShareCardPalette.tint.opacity(0.65),
                    RunShareCardPalette.speed.opacity(0.35),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 2.5)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
        .monospacedDigit()
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(RunShareCardPalette.tint)
                Text("RunLab")
                    .font(.system(size: 15, weight: .bold, design: .default))
                    .tracking(0.3)
                    .foregroundStyle(RunShareCardPalette.textPrimary)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Image(systemName: session.activitySymbol)
                        .font(.system(size: 10, weight: .semibold))
                    if session.hasDistinctDisplayTitle {
                        Text(session.activityTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(RunShareCardPalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RunShareCardPalette.surfaceTile, in: Capsule())
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(RunShareCardPalette.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(formattedDate)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RunShareCardPalette.textSecondary)
            }
        }
    }

    private var heroMetricsSection: some View {
        let speedMode = WorkoutTelemetryFormatting.speedDisplayMode(for: session.activity)
        let primaryDistance = session.displayDistance

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let primary = primaryDistance {
                    Text(WorkoutTelemetryFormatting.formatDistance(meters: primary.value, activity: session.activity, units: units))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(RunShareCardPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    provenancePill(primary.provenance)
                } else {
                    Text(RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(RunShareCardPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            if primaryDistance != nil || effectiveAverageSpeed != nil || (analysis.averageInclinePercent != nil && session.activity != .swimming) {
                HStack(spacing: 12) {
                    if primaryDistance != nil {
                        heroSecondaryStat(
                            label: "Time",
                            value: RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
                        )
                    }
                    if let avgSpeed = effectiveAverageSpeed {
                        if primaryDistance != nil {
                            Rectangle()
                                .fill(RunShareCardPalette.hairline)
                                .frame(width: 1, height: 28)
                        }
                        heroSecondaryStat(
                            label: speedMode == .speed ? "Speed" : "Pace",
                            value: WorkoutTelemetryFormatting.formatSpeedOrPace(
                                metersPerSecond: avgSpeed,
                                activity: session.activity,
                                units: units
                            )
                        )
                    }
                    if session.activity != .swimming, let avgIncline = analysis.averageInclinePercent {
                        Rectangle()
                            .fill(RunShareCardPalette.hairline)
                            .frame(width: 1, height: 28)
                        heroSecondaryStat(
                            label: "Grade",
                            value: RunLabFormatting.formatGrade(percent: avgIncline)
                        )
                    }
                }
            }
        }
    }

    private func heroSecondaryStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(RunShareCardPalette.textTertiary)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(RunShareCardPalette.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func flatEquivalentStrip(_ result: FlatEquivalentResult) -> some View {
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        let actualSpeed = result.actualDurationSeconds > 0
            ? result.actualDistanceMeters / result.actualDurationSeconds
            : 0
        let flatSpeed = result.equivalentFlatSpeedMetersPerSecond > 0.1
            ? result.equivalentFlatSpeedMetersPerSecond
            : (result.estimatedFlatDurationSeconds > 0 ? result.actualDistanceMeters / result.estimatedFlatDurationSeconds : 0)
        let actualPaceText = RunLabFormatting.formatPace(metersPerSecond: actualSpeed, units: units)
        let flatPaceText = RunLabFormatting.formatPace(metersPerSecond: flatSpeed, units: units)

        let paceDelta: Double = (actualSpeed > 0.1 && flatSpeed > 0.1)
            ? (unitMeters / flatSpeed) - (unitMeters / actualSpeed)
            : 0
        let isFaster = paceDelta <= -0.5
        let isSlower = paceDelta >= 0.5
        let deltaText = abs(paceDelta) < 0.5
            ? "0:00\(units.paceUnitShort)"
            : "\(RunLabFormatting.formatSignedDurationDelta(seconds: paceDelta))\(units.paceUnitShort)"
        let deltaColor = isFaster
            ? RunShareCardPalette.positiveDelta
            : (isSlower ? RunShareCardPalette.warning : RunShareCardPalette.textSecondary)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("FLAT PACE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(RunShareCardPalette.textSecondary)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(RunShareCardPalette.incline)
                    Text("+\(RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units))")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(RunShareCardPalette.textSecondary)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Text(actualPaceText)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(RunShareCardPalette.textSecondary)

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(RunShareCardPalette.textTertiary)

                Text(flatPaceText)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(RunShareCardPalette.textPrimary)

                Spacer(minLength: 4)

                Text(deltaText)
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(deltaColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(deltaColor.opacity(0.15), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RunShareCardPalette.surfaceStrip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var miniTraceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let heartRange = traceGeometry.heartRange {
                miniTrackCard(
                    title: "Heart Rate",
                    rangeText: "\(Int(heartRange.lowerBound.rounded()))–\(Int(heartRange.upperBound.rounded())) bpm",
                    segments: traceGeometry.heartSegments,
                    range: heartRange,
                    effectiveBins: traceGeometry.heartEffectiveBins,
                    minimumSpan: 20,
                    color: RunShareCardPalette.heartRate,
                    showIntervals: false
                )
            }

            if let speedRange = traceGeometry.speedRange {
                miniTrackCard(
                    title: "Speed",
                    rangeText: "\(speedRange.lowerBound.formatted(.number.precision(.fractionLength(1))))–\(speedRange.upperBound.formatted(.number.precision(.fractionLength(1)))) \(units.speedUnitShort)",
                    segments: traceGeometry.speedSegments,
                    range: speedRange,
                    effectiveBins: traceGeometry.speedEffectiveBins,
                    minimumSpan: units == .imperial ? 1.0 : 1.5,
                    color: RunShareCardPalette.speed,
                    showIntervals: session.isIndoorRun
                )
            }

            HStack {
                Text("0:00")
                Spacer()
                if !traceGeometry.gapBands.isEmpty {
                    Text("Dots mark pauses")
                }
                Spacer()
                Text(RunLabFormatting.formatDuration(seconds: traceGeometry.maxElapsed))
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(RunShareCardPalette.textTertiary)
        }
    }

    private func miniTrackCard(
        title: String,
        rangeText: String,
        segments: [[MiniTraceGeometry.Point]],
        range: ClosedRange<Double>,
        effectiveBins: Int,
        minimumSpan: Double,
        color: Color,
        showIntervals: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.45)
                    .foregroundStyle(RunShareCardPalette.textSecondary)
                Spacer()
                Text(rangeText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(RunShareCardPalette.textTertiary)
            }

            Canvas { context, size in
                let maxX = max(1.0, traceGeometry.maxElapsed)
                func xCoord(_ elapsed: Double) -> CGFloat {
                    CGFloat(min(1, max(0, elapsed / maxX))) * size.width
                }

                for level in [0.0, 0.5, 1.0] {
                    let y = 8 + CGFloat(level) * max(1, size.height - 16)
                    var guide = Path()
                    guide.move(to: CGPoint(x: 0, y: y))
                    guide.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(guide, with: .color(RunShareCardPalette.guideLine), lineWidth: 0.75)
                }

                if showIntervals {
                    for interval in traceGeometry.intervalBands {
                        let left = xCoord(interval.lowerBound)
                        let right = xCoord(interval.upperBound)
                        let rect = CGRect(x: left, y: 0, width: max(1, right - left), height: size.height)
                        context.fill(Path(rect), with: .color(RunShareCardPalette.speed.opacity(0.08)))
                    }
                }

                let activeBins = [
                    traceGeometry.heartRange != nil ? traceGeometry.heartEffectiveBins : nil,
                    traceGeometry.speedRange != nil ? traceGeometry.speedEffectiveBins : nil
                ].compactMap { $0 }.max() ?? 56
                let pauseGridBins = min(MiniTraceGeometry.maxTargetBins, max(12, activeBins))
                let dotStep = max(1.0, maxX / Double(pauseGridBins))
                let baselineY = size.height - 4
                for gap in traceGeometry.gapBands {
                    var dotSeconds: [Double] = []
                    let startBin = max(0, Int((gap.lowerBound / dotStep).rounded(.down)))
                    let endBin = min(pauseGridBins - 1, Int((gap.upperBound / dotStep).rounded(.down)))
                    if startBin <= endBin {
                        for bin in startBin...endBin {
                            let center = (Double(bin) + 0.5) * dotStep
                            if gap.contains(center) {
                                dotSeconds.append(center)
                            }
                        }
                    }
                    if dotSeconds.isEmpty {
                        dotSeconds = [(gap.lowerBound + gap.upperBound) / 2.0]
                    }
                    for sec in dotSeconds {
                        let cx = xCoord(sec)
                        let dotRect = CGRect(x: cx - 1.2, y: baselineY - 1.2, width: 2.4, height: 2.4)
                        context.fill(Path(ellipseIn: dotRect), with: .color(RunShareCardPalette.textTertiary.opacity(0.65)))
                    }
                }

                drawSeries(
                    context: &context,
                    size: size,
                    segments: segments,
                    range: range,
                    effectiveBins: effectiveBins,
                    minimumSpan: minimumSpan,
                    color: color,
                    xCoord: xCoord
                )
            }
            .frame(height: 64)
            .background(RunShareCardPalette.surfaceTile.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func drawSeries(
        context: inout GraphicsContext,
        size: CGSize,
        segments: [[MiniTraceGeometry.Point]],
        range: ClosedRange<Double>,
        effectiveBins: Int,
        minimumSpan: Double,
        color: Color,
        xCoord: (Double) -> CGFloat
    ) {
        let totalCount = segments.reduce(0) { $0 + $1.count }
        let width: CGFloat = {
            if totalCount <= 20 || effectiveBins < 45 { return 3.0 }
            if effectiveBins < 68 { return 2.6 }
            return 2.2
        }()
        let radius = width / 2.0

        for segment in segments {
            for point in segment {
                let x = min(size.width - radius, max(radius, xCoord(point.elapsed)))
                let yHigh = MiniTraceGeometry.normalizedY(value: point.high, range: range, minimumSpan: minimumSpan, height: size.height)
                let yLow = MiniTraceGeometry.normalizedY(value: point.low, range: range, minimumSpan: minimumSpan, height: size.height)
                let topY = min(yHigh, yLow)
                let bottomY = max(yHigh, yLow)
                let rect = CGRect(x: x - radius, y: topY - radius, width: width, height: (bottomY - topY) + width)
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
            }
        }
    }

    private var physiologyStrip: some View {
        let tiles = physiologyTilesData
        let vo2 = session.isIndoorRun ? displayedVO2Max : nil

        return Group {
            if !tiles.isEmpty || vo2 != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if !tiles.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(tiles, id: \.label) { item in
                                physiologyTile(
                                    label: item.label,
                                    value: item.value,
                                    accent: RunShareCardPalette.textPrimary
                                )
                            }
                        }
                    }

                    if let vo2 {
                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Text("Est. VO₂ Max")
                                    .font(.system(size: 11, weight: .bold))
                                Text("\(vo2.vo2MaxMLKgMin.formatted(.number.precision(.fractionLength(1)))) mL/kg/min")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(RunShareCardPalette.vo2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RunShareCardPalette.vo2.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func physiologyTile(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.3)
                .foregroundStyle(RunShareCardPalette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RunShareCardPalette.surfaceTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func provenancePill(_ provenance: MeasurementProvenance) -> some View {
        let color = RunShareCardPalette.provenanceColor(provenance)
        return HStack(spacing: 3) {
            Image(systemName: provenance.symbolName)
                .font(.system(size: 10, weight: .semibold))
            Text(provenance.shortBadge)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct RunShareCardSheet: View {
    private struct PosterHeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            let next = nextValue()
            if next > 0 { value = next }
        }
    }

    let session: MatchedRunSession
    let analysis: WorkoutAnalysisSnapshot
    let units: UnitPreference
    var effectiveVO2Max: MetricAvailability<VO2MaxEstimate>? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var renderedURL: URL?
    #if canImport(UIKit)
    @State private var renderedUIImage: UIImage?
    #endif
    @State private var renderFailed = false
    @State private var isRendering = false
    @State private var posterHeight: CGFloat?

    private var cardPoster: RunShareCardPoster {
        RunShareCardPoster(session: session, analysis: analysis, units: units, effectiveVO2Max: effectiveVO2Max)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let availableWidth = max(1, geometry.size.width - RunLabSpacing.lg * 2)
                let previewScale = min(1.0, availableWidth / 390.0)
                ScrollView {
                    cardPoster
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(RunShareCardPalette.hairline, lineWidth: 1)
                        }
                        .shadow(color: Color.black.opacity(0.32), radius: 18, x: 0, y: 10)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(key: PosterHeightKey.self, value: proxy.size.height)
                            }
                        )
                        .fixedSize()
                        .scaleEffect(previewScale, anchor: .top)
                        .frame(
                            width: 390 * previewScale,
                            height: posterHeight.map { $0 * previewScale },
                            alignment: .top
                        )
                        .onPreferenceChange(PosterHeightKey.self) { height in
                            if height > 0 { posterHeight = height }
                        }
                        .padding(RunLabSpacing.lg)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Summary card preview for \(session.displayTitle)")
                }
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Divider()
                    Group {
                        if let renderedURL {
                            #if canImport(UIKit)
                            if let renderedUIImage {
                                ShareLink(
                                    item: renderedURL,
                                    preview: SharePreview(
                                        session.displayTitle,
                                        image: Image(uiImage: renderedUIImage)
                                    )
                                ) {
                                    Label("Share Card", systemImage: "square.and.arrow.up")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(RunLabPrimaryButtonStyle())
                                .accessibilityLabel("Share summary card")
                            } else {
                                ShareLink(item: renderedURL) {
                                    Label("Share Card", systemImage: "square.and.arrow.up")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(RunLabPrimaryButtonStyle())
                                .accessibilityLabel("Share summary card")
                            }
                            #else
                            ShareLink(item: renderedURL) {
                                Label("Share Card", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabPrimaryButtonStyle())
                            #endif
                        } else if renderFailed {
                            let layout = dynamicTypeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
                                : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
                            layout {
                                Label("Couldn’t render image", systemImage: "exclamationmark.triangle")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(RunLabTheme.warning)
                                if !dynamicTypeSize.isAccessibilitySize {
                                    Spacer()
                                }
                                Button("Retry") {
                                    renderSharePNG()
                                }
                                .buttonStyle(RunLabSecondaryButtonStyle())
                                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil)
                                .accessibilityLabel("Retry rendering summary card")
                            }
                        } else {
                            HStack(spacing: RunLabSpacing.sm) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Preparing image…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                        }
                    }
                    .padding(.horizontal, RunLabSpacing.lg)
                    .padding(.vertical, RunLabSpacing.md)
                }
                .background(RunLabTheme.surfacePrimary)
            }
            .navigationTitle("Share Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task {
                if renderedURL == nil && !isRendering {
                    renderSharePNG()
                }
            }
            .onDisappear {
                cleanupTemporaryFile()
            }
        }
    }

    @MainActor
    private func renderSharePNG() {
        isRendering = true
        renderFailed = false
        cleanupTemporaryFile()

        let renderer = ImageRenderer(
            content: cardPoster
                .frame(width: 390)
                .environment(\.colorScheme, .dark)
                .environment(\.dynamicTypeSize, .large)
        )
        renderer.scale = 3.0
        renderer.proposedSize = ProposedViewSize(width: 390, height: nil)

        #if canImport(UIKit)
        guard let image = renderer.uiImage, let pngData = image.pngData() else {
            renderFailed = true
            isRendering = false
            return
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let dateStamp = formatter.string(from: session.startDate)
        let idSuffix = session.id.uuidString.prefix(8).lowercased()
        let filename = "runlab-summary-\(dateStamp)-\(idSuffix).png"
        let fm = FileManager.default
        let exportDir = fm.temporaryDirectory.appendingPathComponent("runlab-share-\(UUID().uuidString)", isDirectory: true)
        let tempURL = exportDir.appendingPathComponent(filename)

        do {
            try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            var mutableDir = exportDir
            try? mutableDir.setResourceValues(dirValues)

            try pngData.write(to: tempURL, options: [.atomic])

            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            var mutableFile = tempURL
            try? mutableFile.setResourceValues(fileValues)

            #if os(iOS)
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUnlessOpen],
                ofItemAtPath: tempURL.path
            )
            #endif

            renderedUIImage = image
            renderedURL = tempURL
        } catch {
            try? fm.removeItem(at: exportDir)
            renderFailed = true
        }
        #else
        renderFailed = true
        #endif

        isRendering = false
    }

    private func cleanupTemporaryFile() {
        guard let url = renderedURL else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let parent = url.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("runlab-share-") {
            try? fm.removeItem(at: parent)
        }
        renderedURL = nil
        #if canImport(UIKit)
        renderedUIImage = nil
        #endif
    }
}
