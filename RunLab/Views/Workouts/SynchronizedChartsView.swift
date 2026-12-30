import Charts
import RunLabCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private struct TelemetryTrack {
    struct Sample: Identifiable {
        let id: Int
        let second: Double
        let value: Double
        let segment: Int
        let isSingleton: Bool
    }

    let samples: [Sample]
    let range: ClosedRange<Double>?

    init(
        _ trace: [SynchronizedTracePoint],
        smooth: Bool = false,
        minimumGapSeconds: Double = 10,
        value: (SynchronizedTracePoint) -> Double?
    ) {
        var edges = Set<Int>()
        var segments = Array(repeating: 0, count: trace.count)
        var rawValues = Array<Double?>(repeating: nil, count: trace.count)
        var segmentIndices: [[Int]] = []
        var currentIndices: [Int] = []
        var segment = 0
        var previous: Int?
        var low = Double.infinity
        var high = -Double.infinity

        var crossedPause = false
        for (index, point) in trace.enumerated() {
            if point.qualityFlag == .paused { crossedPause = true }
            guard !point.isGap, let y = value(point), y.isFinite else {
                continue
            }
            if let prev = previous {
                let dt = point.elapsedSeconds - trace[prev].elapsedSeconds
                if crossedPause || dt >= minimumGapSeconds {
                    edges.insert(prev)
                    if !currentIndices.isEmpty {
                        segmentIndices.append(currentIndices)
                        currentIndices = []
                    }
                    segment += 1
                    edges.insert(index)
                }
            } else {
                segment += 1
                edges.insert(index)
            }
            segments[index] = segment
            rawValues[index] = y
            currentIndices.append(index)
            crossedPause = false
            previous = index
            if y < low { low = y }
            if y > high { high = y }
        }
        if let previous { edges.insert(previous) }
        if !currentIndices.isEmpty {
            segmentIndices.append(currentIndices)
        }
        range = low <= high ? low...high : nil

        // Light 3-point moving-average smoothing strictly inside contiguous non-gap segments
        var displayValues = rawValues
        var segmentCounts: [Int: Int] = [:]
        var minimum: Int?
        var maximum: Int?
        var displayLow = Double.infinity
        var displayHigh = -Double.infinity

        for indices in segmentIndices {
            let count = indices.count
            if let first = indices.first {
                segmentCounts[segments[first]] = count
            }
            if smooth && count >= 3 {
                for pos in 1..<(count - 1) {
                    let prevIdx = indices[pos - 1]
                    let currIdx = indices[pos]
                    let nextIdx = indices[pos + 1]
                    if let p = rawValues[prevIdx], let c = rawValues[currIdx], let n = rawValues[nextIdx] {
                        displayValues[currIdx] = (p + c + n) / 3.0
                    }
                }
            }
            for idx in indices {
                if let y = displayValues[idx] {
                    if y < displayLow {
                        displayLow = y
                        minimum = idx
                    }
                    if y > displayHigh {
                        displayHigh = y
                        maximum = idx
                    }
                }
            }
        }

        let limit = 360
        if edges.count < limit, let minimum { edges.insert(minimum) }
        if edges.count < limit, let maximum { edges.insert(maximum) }
        let extra = max(0, limit - edges.count)
        let pool = trace.indices.filter { segments[$0] != 0 && !edges.contains($0) }
        func evenlySpaced(_ indices: [Int], count: Int) -> [Int] {
            if indices.count <= count { return indices }
            return (0..<count).map { indices[$0 * (indices.count - 1) / max(1, count - 1)] }
        }
        let chosen = evenlySpaced(edges.sorted(), count: limit) + evenlySpaced(pool, count: extra)
        samples = chosen.sorted().compactMap { index in
            let point = trace[index]
            guard let y = displayValues[index] else { return nil }
            let seg = segments[index]
            return Sample(
                id: index,
                second: point.elapsedSeconds,
                value: y,
                segment: seg,
                isSingleton: segmentCounts[seg] == 1
            )
        }
    }

    func nearestValue(to targetSecond: Double, maxDistance: Double = 3.0) -> Double? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].second < targetSecond {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let candidate: Sample
        if low == 0 {
            candidate = samples[0]
        } else {
            let prev = samples[low - 1]
            let curr = samples[low]
            candidate = abs(prev.second - targetSecond) <= abs(curr.second - targetSecond) ? prev : curr
        }
        return abs(candidate.second - targetSecond) <= maxDistance ? candidate.value : nil
    }
}

struct SynchronizedChartsView: View {
    let trace: [SynchronizedTracePoint]
    let intervals: [DetectedInterval]
    let units: UnitPreference

    private let heart: TelemetryTrack
    private let speed: TelemetryTrack
    private let grade: TelemetryTrack
    private let heartDomain: ClosedRange<Double>
    private let speedDomain: ClosedRange<Double>
    private let gradeDomain: ClosedRange<Double>
    private let gaps: [ClosedRange<Double>]
    private let end: Double

    private let averageHR: Double?
    private let averageSpeedMPS: Double?
    private let averageIncline: Double?

    @State private var scrubbedSecond: Double?
    @State private var isPinnedByTap = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(trace: [SynchronizedTracePoint], intervals: [DetectedInterval], units: UnitPreference) {
        self.trace = trace
        self.intervals = intervals
        self.units = units
        let heartTrack = TelemetryTrack(trace, smooth: true) { $0.heartRateBPM }
        let speedTrack = TelemetryTrack(trace, smooth: true) { point in
            point.speedMetersPerSecond.map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
        }
        let gradeTrack = TelemetryTrack(trace, smooth: false) { $0.inclinePercent }
        heart = heartTrack
        speed = speedTrack
        grade = gradeTrack
        heartDomain = Self.paddedDomain(
            values: heartTrack.samples.map(\.value),
            minimumSpan: 20,
            floorAtZero: false
        )
        speedDomain = Self.paddedDomain(
            values: speedTrack.samples.map(\.value),
            minimumSpan: units == .imperial ? 1.0 : 1.5,
            floorAtZero: false,
            topHeadroomRatio: 0.15,
            minimumTopHeadroom: 0.4
        )
        gradeDomain = Self.paddedDomain(
            values: gradeTrack.samples.map(\.value),
            minimumSpan: 2.0,
            floorAtZero: true
        )
        let maximum = max(1, trace.last?.elapsedSeconds ?? 0)
        end = maximum

        var bands: [ClosedRange<Double>] = []
        var start: Double?
        var hrSum = 0.0, hrCount = 0
        var spdSum = 0.0, spdCount = 0
        var incSum = 0.0, incCount = 0

        for point in trace {
            if point.isGap {
                if start == nil { start = max(0, point.elapsedSeconds - 0.5) }
            } else {
                if let left = start {
                    bands.append(left...(point.elapsedSeconds - 0.5))
                    start = nil
                }
                if let hr = point.heartRateBPM, hr.isFinite {
                    hrSum += hr; hrCount += 1
                }
                if let spd = point.speedMetersPerSecond, spd.isFinite, spd > 0.1 {
                    spdSum += spd; spdCount += 1
                }
                if let inc = point.inclinePercent, inc.isFinite {
                    incSum += inc; incCount += 1
                }
            }
        }
        if let start { bands.append(start...maximum) }
        gaps = bands.filter { $0.upperBound - $0.lowerBound >= 10 }

        averageHR = hrCount > 0 ? hrSum / Double(hrCount) : nil
        averageSpeedMPS = spdCount > 0 ? spdSum / Double(spdCount) : nil
        averageIncline = incCount > 0 ? incSum / Double(incCount) : nil
    }

    private var selected: SynchronizedTracePoint? {
        guard !trace.isEmpty else { return nil }
        return nearestTracePoint(to: scrubbedSecond ?? 0)
    }

    private var xAxisTicks: [Double] {
        let mid1 = end / 3.0
        let mid2 = end * 2.0 / 3.0
        if end < 120 {
            return [0, end / 2.0, end]
        }
        return [0, mid1, mid2, end]
    }

    private func nearestTraceIndex(to target: Double) -> Int? {
        guard !trace.isEmpty else { return nil }
        var low = 0
        var high = trace.count - 1
        while low < high {
            let mid = (low + high) / 2
            if trace[mid].elapsedSeconds < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return 0 }
        let prev = trace[low - 1]
        let curr = trace[low]
        return abs(prev.elapsedSeconds - target) <= abs(curr.elapsedSeconds - target) ? low - 1 : low
    }

    private func nearestTracePoint(to target: Double) -> SynchronizedTracePoint? {
        nearestTraceIndex(to: target).map { trace[$0] }
    }

    private func updateScrubbedSecond(_ rawSecond: Double, pinned: Bool) {
        let clamped = min(end, max(0, rawSecond))
        if let current = scrubbedSecond,
           nearestTraceIndex(to: current) == nearestTraceIndex(to: clamped) {
            if isPinnedByTap != pinned {
                isPinnedByTap = pinned
            }
            return
        }
        isPinnedByTap = pinned
        scrubbedSecond = clamped
    }

    private static func paddedDomain(
        values: [Double],
        minimumSpan: Double,
        floorAtZero: Bool,
        topHeadroomRatio: Double = 0.12,
        minimumTopHeadroom: Double = 0
    ) -> ClosedRange<Double> {
        guard let rawMin = values.min(), let rawMax = values.max() else {
            return 0...max(1, minimumSpan)
        }
        let rawSpan = max(0, rawMax - rawMin)
        var lower: Double
        var upper: Double
        if rawSpan >= minimumSpan {
            let bottomPad = rawSpan * 0.12
            let topPad = max(minimumTopHeadroom, rawSpan * topHeadroomRatio)
            lower = rawMin - bottomPad
            upper = rawMax + topPad
        } else {
            let center = (rawMin + rawMax) / 2
            lower = center - minimumSpan / 2
            upper = center + minimumSpan / 2
            let minUpper = rawMax + max(minimumTopHeadroom, rawSpan * topHeadroomRatio)
            if upper < minUpper {
                upper = minUpper
            }
        }
        if floorAtZero && rawMin >= 0 && lower < 0 {
            lower = 0
            upper = max(upper, minimumSpan)
        }
        if upper <= lower {
            upper = lower + max(1, minimumSpan)
        }
        return lower...upper
    }

    private var visibleTrackCount: Int {
        (heart.range != nil ? 1 : 0)
            + (speed.range != nil ? 1 : 0)
            + (grade.range != nil ? 1 : 0)
    }

    private func adjustScrub(_ direction: AccessibilityAdjustmentDirection) {
        let base = selected?.elapsedSeconds ?? 0
        let magnitude = max(5.0, (end / 30.0).rounded())
        let step = direction == .increment ? magnitude : -magnitude
        isPinnedByTap = true
        scrubbedSecond = min(end, max(0, base + step))
    }

    var body: some View {
        let bottomTrackID: String? = {
            if grade.range != nil { return "grade" }
            if speed.range != nil { return "speed" }
            if heart.range != nil { return "heart" }
            return nil
        }()
        let isSingleTrack = visibleTrackCount == 1
        let isScrubbing = scrubbedSecond != nil

        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if !isSingleTrack && visibleTrackCount > 0 {
                readoutHeader
                Divider()
            }

            if heart.range != nil {
                track(
                    heart,
                    "Heart Rate",
                    RunLabTheme.heartRate,
                    unit: "bpm",
                    rangeFractionDigits: 0...0,
                    height: 136,
                    yDomain: heartDomain,
                    yAxisTickCount: 3,
                    interpolation: .catmullRom,
                    work: true,
                    showTimeAxis: bottomTrackID == "heart",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { point in
                        guard point.qualityFlag != .paused, !gaps.contains(where: { $0.contains(point.elapsedSeconds) }) else { return nil }
                        return heart.nearestValue(to: point.elapsedSeconds, maxDistance: 15) ?? point.heartRateBPM
                    }
                )
            }
            if speed.range != nil {
                track(
                    speed,
                    "Speed",
                    RunLabTheme.speed,
                    unit: units.speedUnitShort,
                    rangeFractionDigits: 1...1,
                    height: 136,
                    yDomain: speedDomain,
                    yAxisTickCount: 4,
                    interpolation: .monotone,
                    work: true,
                    showTimeAxis: bottomTrackID == "speed",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { point in
                        guard !point.isGap, let mps = point.speedMetersPerSecond else { return nil }
                        let raw = RunLabFormatting.speedValue(metersPerSecond: mps, units: units)
                        return speed.nearestValue(to: point.elapsedSeconds) ?? raw
                    }
                )
            }
            if grade.range != nil {
                track(
                    grade,
                    "Grade",
                    RunLabTheme.incline,
                    unit: "%",
                    rangeFractionDigits: 1...1,
                    height: 88,
                    yDomain: gradeDomain,
                    yAxisTickCount: 3,
                    interpolation: .stepEnd,
                    showTimeAxis: bottomTrackID == "grade",
                    inlineScrubReadout: isSingleTrack && isScrubbing,
                    selectedValue: { point in
                        guard !point.isGap else { return nil }
                        return point.inclinePercent
                    }
                )
            }
        }
        .monospacedDigit()
        .padding(RunLabSpacing.lg)
        .runLabSurface()
        .sensoryFeedback(.selection, trigger: scrubbedSecond.map { Int($0.rounded()) }) { _, new in
            new != nil
        }
    }

    private var readoutHeader: some View {
        let isScrubbing = scrubbedSecond != nil
        let point = isScrubbing ? selected : nil

        let hrValue: Double? = {
            guard isScrubbing else { return averageHR }
            guard let point else { return nil }
            guard point.qualityFlag != .paused, !gaps.contains(where: { $0.contains(point.elapsedSeconds) }) else { return nil }
            return heart.nearestValue(to: point.elapsedSeconds, maxDistance: 15) ?? point.heartRateBPM
        }()
        let speedValueMPS = isScrubbing ? point?.speedMetersPerSecond : averageSpeedMPS
        let inclineValue = isScrubbing ? point?.inclinePercent : averageIncline

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            ZStack(alignment: .leading) {
                Text("Average")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .opacity(point == nil ? 1 : 0)
                    .accessibilityHidden(point != nil)

                if let point {
                    HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                        let isRealGap = point.qualityFlag == .paused || gaps.contains { $0.contains(point.elapsedSeconds) }
                        Text(RunLabFormatting.formatDuration(seconds: point.elapsedSeconds))
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                            .accessibilityLabel("Elapsed \(Duration.seconds(point.elapsedSeconds).formatted(.units()))")
                        if isRealGap {
                            Text(point.qualityFlag == .paused ? "Paused" : "No signal")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(RunLabTheme.warning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RunLabTheme.warning.opacity(0.14), in: Capsule())
                        }
                        Spacer(minLength: 0)
                        if isPinnedByTap {
                            Button {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, -10)
                            .accessibilityLabel("Clear selection")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: typeSize.isAccessibilitySize ? nil : 24, alignment: .leading)

            let columns = Array(
                repeating: GridItem(.flexible(), spacing: RunLabSpacing.sm, alignment: .leading),
                count: max(1, typeSize.isAccessibilitySize ? min(2, visibleTrackCount) : visibleTrackCount)
            )
            LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.xs) {
                if speed.range != nil {
                    paceReading(isScrubbing ? "Pace" : "Avg Pace", speedValueMPS, RunLabTheme.speed)
                }
                if heart.range != nil {
                    numericReading(isScrubbing ? "HR" : "Avg HR", hrValue, "bpm", RunLabTheme.heartRate, "Heart rate", decimals: 0)
                }
                if grade.range != nil {
                    numericReading("Grade", inclineValue, "%", RunLabTheme.incline, "Grade", decimals: 1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAdjustableAction(adjustScrub)
        }
    }

    private func numericReading(
        _ name: String,
        _ value: Double?,
        _ unit: String,
        _ color: Color,
        _ label: String,
        decimals: Int
    ) -> some View {
        let formatted = value.map { $0.formatted(.number.precision(.fractionLength(decimals))) }
        let isPercent = unit == "%"
        let spokenValue = formatted.map {
            if unit.isEmpty { return $0 }
            return isPercent ? "\($0)%" : "\($0) \(unit)"
        } ?? "unavailable"
        return VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: isPercent ? 0 : 2) {
                Text(formatted.map { isPercent ? "\($0)%" : $0 } ?? "—")
                    .font(.callout.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(formatted != nil ? color : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if formatted != nil && !unit.isEmpty && !isPercent {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityLabel("\(label), \(spokenValue)")
    }

    private func paceReading(_ name: String, _ metersPerSecond: Double?, _ color: Color) -> some View {
        let formatted: (number: String, unit: String)? = {
            guard let mps = metersPerSecond, mps > 0.1, mps.isFinite else { return nil }
            let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
            let secondsPerUnit = unitMeters / mps
            guard secondsPerUnit.isFinite, secondsPerUnit > 0, secondsPerUnit < 3600 else { return nil }
            let rounded = Int(secondsPerUnit.rounded())
            return (String(format: "%d:%02d", rounded / 60, rounded % 60), units.paceUnitShort)
        }()

        return VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(formatted?.number ?? "—")
                    .font(.callout.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(formatted != nil ? color : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let unit = formatted?.unit {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityLabel("Pace, \(formatted.map { "\($0.number) \($0.unit)" } ?? "unavailable")")
    }

    private func track(
        _ data: TelemetryTrack,
        _ label: String,
        _ color: Color,
        unit: String,
        rangeFractionDigits: ClosedRange<Int>,
        height: CGFloat,
        yDomain: ClosedRange<Double>,
        yAxisTickCount: Int = 3,
        interpolation: InterpolationMethod,
        work: Bool = false,
        showTimeAxis: Bool = false,
        inlineScrubReadout: Bool = false,
        selectedValue: @escaping (SynchronizedTracePoint) -> Double?
    ) -> some View {
        let unitSuffix = unit == "%" ? "%" : " \(unit)"
        let scrubPoint = inlineScrubReadout ? selected : nil
        let isRealGap = scrubPoint.map { point in point.qualityFlag == .paused || gaps.contains { $0.contains(point.elapsedSeconds) } } ?? false
        let scrubVal = scrubPoint.flatMap(selectedValue)

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            ZStack(alignment: .leading) {
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let range = data.range {
                        Text("\(range.lowerBound.formatted(.number.precision(.fractionLength(rangeFractionDigits))))–\(range.upperBound.formatted(.number.precision(.fractionLength(rangeFractionDigits))))\(unitSuffix)")
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(inlineScrubReadout ? 0 : 1)
                .accessibilityHidden(inlineScrubReadout)

                if let point = scrubPoint {
                    HStack(alignment: .center, spacing: 8) {
                        Circle()
                            .fill(color)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(RunLabFormatting.formatDuration(seconds: point.elapsedSeconds))
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isRealGap {
                            Text(point.qualityFlag == .paused ? "Paused" : "No signal")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(RunLabTheme.warning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RunLabTheme.warning.opacity(0.14), in: Capsule())
                        } else if let scrubVal {
                            let formatted = scrubVal.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                            Text("\(formatted)\(unitSuffix)")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(color)
                                .lineLimit(1)
                        } else {
                            Text("—")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if isPinnedByTap {
                            Button {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, -10)
                            .accessibilityLabel("Clear selection")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: typeSize.isAccessibilitySize ? nil : 24, alignment: .leading)
            plot(
                data,
                title: label,
                unit: unit,
                rangeFractionDigits: rangeFractionDigits,
                color: color,
                height: height,
                yDomain: yDomain,
                yAxisTickCount: yAxisTickCount,
                interpolation: interpolation,
                work: work,
                showTimeAxis: showTimeAxis,
                selectedValue: selectedValue
            )
        }
    }

    private func plot(
        _ data: TelemetryTrack,
        title: String,
        unit: String,
        rangeFractionDigits: ClosedRange<Int>,
        color: Color,
        height: CGFloat,
        yDomain: ClosedRange<Double>,
        yAxisTickCount: Int,
        interpolation: InterpolationMethod,
        work: Bool,
        showTimeAxis: Bool,
        selectedValue: @escaping (SynchronizedTracePoint) -> Double?
    ) -> some View {
        let unitSuffix = unit == "%" ? "%" : " \(unit)"
        let summaryLabel: String = {
            if let range = data.range {
                let low = range.lowerBound.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                let high = range.upperBound.formatted(.number.precision(.fractionLength(rangeFractionDigits)))
                return "\(title), \(low) to \(high)\(unitSuffix)."
            }
            return "\(title) chart."
        }()
        let axisFractionDigits: ClosedRange<Int> = rangeFractionDigits == 0...0 ? 0...0 : 0...1
        let scrubPoint = scrubbedSecond != nil ? selected : nil
        let scrubY = scrubPoint.flatMap(selectedValue)

        return Chart {
            if work {
                ForEach(intervals) { interval in
                    RectangleMark(
                        xStart: .value("Start", interval.startOffsetSeconds),
                        xEnd: .value("End", interval.endOffsetSeconds)
                    )
                    .foregroundStyle(RunLabTheme.speed.opacity(0.08))
                }
            }
            ForEach(gaps.indices, id: \.self) { i in
                RectangleMark(
                    xStart: .value("Gap start", gaps[i].lowerBound),
                    xEnd: .value("Gap end", gaps[i].upperBound)
                )
                .foregroundStyle(Color.secondary.opacity(0.16))
            }
            ForEach(data.samples) { sample in
                if sample.isSingleton {
                    PointMark(
                        x: .value("Time", sample.second),
                        y: .value("Value", sample.value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(28)
                } else {
                    AreaMark(
                        x: .value("Time", sample.second),
                        yStart: .value("Base", yDomain.lowerBound),
                        yEnd: .value("Value", sample.value),
                        series: .value("Segment", sample.segment)
                    )
                    .interpolationMethod(interpolation)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [color.opacity(0.28), color.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", sample.second),
                        y: .value("Value", sample.value),
                        series: .value("Segment", sample.segment)
                    )
                    .interpolationMethod(interpolation)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            if let scrubPoint {
                RuleMark(x: .value("Time", scrubPoint.elapsedSeconds))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
                if let scrubY {
                    PointMark(
                        x: .value("Time", scrubPoint.elapsedSeconds),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(color.opacity(0.28))
                    .symbolSize(140)

                    PointMark(
                        x: .value("Time", scrubPoint.elapsedSeconds),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(76)

                    PointMark(
                        x: .value("Time", scrubPoint.elapsedSeconds),
                        y: .value("Value", scrubY)
                    )
                    .foregroundStyle(color)
                    .symbolSize(36)
                }
            }
        }
        .chartXScale(domain: 0...end, range: .plotDimension(startPadding: 4, endPadding: 4))
        .chartYScale(domain: yDomain)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: yAxisTickCount)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75))
                    .foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(axisFractionDigits))))
                            .font(.caption2)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary.opacity(0.85))
                    }
                }
            }
        }
        .chartXAxis {
            if showTimeAxis {
                AxisMarks(values: xAxisTicks) { value in
                    AxisValueLabel {
                        if let second = value.as(Double.self) {
                            Text(RunLabFormatting.formatDuration(seconds: second))
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary.opacity(0.85))
                        }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                #if canImport(UIKit)
                HoldScrubOverlay(
                    isInPlot: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return false }
                        let frame = geo[plotFrame]
                        return (frame.minX...frame.maxX).contains(locationX)
                    },
                    onTap: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(locationX) else { return }
                        let x = locationX - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            let clamped = min(end, max(0, second))
                            if isPinnedByTap, let current = scrubbedSecond, abs(current - clamped) < max(2, end * 0.03) {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } else {
                                updateScrubbedSecond(clamped, pinned: true)
                            }
                        }
                    },
                    onScrub: { locationX in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(locationX) else { return }
                        let x = locationX - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            updateScrubbedSecond(second, pinned: false)
                        }
                    },
                    onEnd: {
                        if !isPinnedByTap {
                            scrubbedSecond = nil
                        }
                    }
                )
                #else
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let frame = geo[plotFrame]
                        guard (frame.minX...frame.maxX).contains(location.x) else { return }
                        let x = location.x - frame.origin.x
                        if let second = proxy.value(atX: x, as: Double.self) {
                            let clamped = min(end, max(0, second))
                            if isPinnedByTap, let current = scrubbedSecond, abs(current - clamped) < max(2, end * 0.03) {
                                scrubbedSecond = nil
                                isPinnedByTap = false
                            } else {
                                updateScrubbedSecond(clamped, pinned: true)
                            }
                        }
                    }
                    .gesture(
                        LongPressGesture(minimumDuration: 0.14)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                            .onChanged { value in
                                guard case let .second(true, drag) = value,
                                      let location = drag?.location,
                                      let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                guard (frame.minX...frame.maxX).contains(location.x) else { return }
                                let x = location.x - frame.origin.x
                                if let second = proxy.value(atX: x, as: Double.self) {
                                    updateScrubbedSecond(second, pinned: false)
                                }
                            }
                            .onEnded { _ in
                                if !isPinnedByTap {
                                    scrubbedSecond = nil
                                }
                            }
                    )
                #endif
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summaryLabel)
        .accessibilityAdjustableAction(adjustScrub)
    }
}

#if canImport(UIKit)
private struct HoldScrubOverlay: UIViewRepresentable {
    let isInPlot: (CGFloat) -> Bool
    let onTap: (CGFloat) -> Void
    let onScrub: (CGFloat) -> Void
    let onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isInPlot: isInPlot, onTap: onTap, onScrub: onScrub, onEnd: onEnd)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator

        let press = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePress(_:))
        )
        press.minimumPressDuration = 0.20
        press.allowableMovement = 10
        press.cancelsTouchesInView = true
        press.delegate = context.coordinator

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator

        context.coordinator.panRecognizer = pan
        context.coordinator.pressRecognizer = press
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isInPlot = isInPlot
        context.coordinator.onTap = onTap
        context.coordinator.onScrub = onScrub
        context.coordinator.onEnd = onEnd
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.unlockScrollView()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isInPlot: (CGFloat) -> Bool
        var onTap: (CGFloat) -> Void
        var onScrub: (CGFloat) -> Void
        var onEnd: () -> Void
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var pressRecognizer: UILongPressGestureRecognizer?
        private weak var lockedScrollView: UIScrollView?
        private var isPanActive = false
        private var isPressActive = false

        init(
            isInPlot: @escaping (CGFloat) -> Bool,
            onTap: @escaping (CGFloat) -> Void,
            onScrub: @escaping (CGFloat) -> Void,
            onEnd: @escaping () -> Void
        ) {
            self.isInPlot = isInPlot
            self.onTap = onTap
            self.onScrub = onScrub
            self.onEnd = onEnd
        }

        private func enclosingScrollView(from view: UIView) -> UIScrollView? {
            var current: UIView? = view.superview
            while let ancestor = current {
                if let scrollView = ancestor as? UIScrollView {
                    return scrollView
                }
                current = ancestor.superview
            }
            return nil
        }

        private func lockScrollView(from view: UIView) {
            guard lockedScrollView == nil, let scrollView = enclosingScrollView(from: view) else { return }
            if scrollView.isScrollEnabled {
                scrollView.isScrollEnabled = false
                lockedScrollView = scrollView
            }
        }

        func unlockScrollView() {
            isPanActive = false
            isPressActive = false
            lockedScrollView?.isScrollEnabled = true
            lockedScrollView = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view = gestureRecognizer.view else { return false }
            if let window = view.window, gestureRecognizer.location(in: window).x < 28 {
                return false
            }
            let localX = gestureRecognizer.location(in: view).x
            guard isInPlot(localX) else { return false }
            if let scrollView = enclosingScrollView(from: view),
               scrollView.isDragging || scrollView.isDecelerating {
                return false
            }
            if let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: view)
                return abs(velocity.x) > abs(velocity.y) * 1.1
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if otherGestureRecognizer.view is UIScrollView {
                return false
            }
            return (gestureRecognizer === pressRecognizer && otherGestureRecognizer === panRecognizer)
                || (gestureRecognizer === panRecognizer && otherGestureRecognizer === pressRecognizer)
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let view = recognizer.view,
                  !isPanActive,
                  !isPressActive else { return }
            onTap(recognizer.location(in: view).x)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPanActive = true
                lockScrollView(from: view)
                onScrub(recognizer.location(in: view).x)
            case .changed:
                if isPanActive {
                    onScrub(recognizer.location(in: view).x)
                }
            case .ended, .cancelled, .failed:
                guard isPanActive else { return }
                isPanActive = false
                if !isPressActive {
                    unlockScrollView()
                    onEnd()
                }
            default:
                break
            }
        }

        @objc func handlePress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPressActive = true
                lockScrollView(from: view)
                onScrub(recognizer.location(in: view).x)
            case .changed:
                if isPressActive {
                    onScrub(recognizer.location(in: view).x)
                }
            case .ended, .cancelled, .failed:
                guard isPressActive else { return }
                isPressActive = false
                if !isPanActive {
                    unlockScrollView()
                    onEnd()
                }
            default:
                break
            }
        }
    }
}
#endif
